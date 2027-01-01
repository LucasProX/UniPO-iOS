import SwiftUI
import UniPOCore
import UniPOUI

/// Notifications only request a recheck. Neither a notification nor a
/// previously displayed letter can supply an authority or an organization.
struct DutyLetterRequest {
    let viewer: TeamViewer
    var review = false
    static let name = Notification.Name("unipo.duty.letter.refresh")
    func post() { NotificationCenter.default.post(name: Self.name, object: self) }
}

struct DutyLetterHost: ViewModifier {
    let blocked: Bool
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var request = UUID()
    @State private var review: TeamViewer?
    @State private var bound: Subject?
    @State private var letters: [DutyLetter] = []
    @State private var acknowledged = Set<DutyLetter.Stamp>()
    @State private var checking = false
    @State private var issue: String?
    @State private var typing = false

    private struct Subject: Hashable {
        let viewer: TeamViewer
        let uid: String
        let college, major: Int64?
        let server: URL
    }
    private struct Request: Hashable {
        let subject: Subject?
        let token: UUID
    }

    private var subject: Subject? {
        guard phase == .active, auth.isAuthenticated, !auth.isRestoring,
              !auth.isSessionRecoveryPending, !auth.loginRequested,
              let holder = auth.profile, holder.onboardingCompleted != false, holder.id > 0,
              (holder.schoolId ?? 0) > 0 else { return nil }
        return Subject(viewer: TeamViewer(auth), uid: holder.publicUid,
                       college: holder.collegeId, major: holder.majorId, server: AppConfig.apiBaseURL)
    }
    private var current: DutyLetter? {
        guard subject != nil, subject == bound, let letter = letters.first,
              (letter.expiration ?? .distantFuture) > Date() else { return nil }
        return letter
    }

    func body(content: Content) -> some View {
        let key = Request(subject: subject, token: request)
        let valid = !blocked && !typing && subject != nil && subject == bound
        let letter = valid ? current : nil
        let visible = valid && (letter != nil || checking || issue != nil)
        content
            .allowsHitTesting(!visible)
            .accessibilityHidden(visible)
            .overlay {
                if visible {
                    ZStack {
                        Color.black.opacity(0.40).ignoresSafeArea()
                        if let letter, let profile = auth.profile {
                            DutyLetterPaper(letter: letter, recipient: profile.nickname,
                                            another: letters.count > 1) {
                                finish(letter, request: key)
                            }
                            .id(letter.id)
                            .padding(.horizontal, 21).padding(.vertical, 24)
                            .task(id: letter.expiration) {
                                guard let end = letter.expiration else { return }
                                while end > Date() {
                                    do { try await Task.sleep(for: .seconds(min(3600, max(0.05, end.timeIntervalSinceNow)))) }
                                    catch { return }
                                }
                                guard !Task.isCancelled, key.token == request else { return }
                                invalidate()
                            }
                        } else {
                            VStack(spacing: 16) {
                                if let issue { Text(issue).font(.body).multilineTextAlignment(.center) }
                                else { UniBusy(); Text("正在核对任职信息…") }
                                Button(checking ? "取消" : "知道了") { invalidate() }
                                    .buttonStyle(UniAction(primary: true))
                            }
                            .padding(24).frame(maxWidth: 330)
                            .background(UniColor.surface, in: RoundedRectangle(cornerRadius: 24))
                        }
                    }
                    // The page behind the letter is already hidden above.
                    // VoiceOver should read a document, not a system alert.
                    .accessibilityElement(children: .contain)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in typing = false }
            .onReceive(NotificationCenter.default.publisher(for: DutyLetterRequest.name)) { note in
                guard let command = note.object as? DutyLetterRequest, command.viewer == subject?.viewer else { return }
                invalidate()
                if command.review { review = command.viewer }
            }
            .task(id: key) { await observe(key) }
    }

    @MainActor private func invalidate() {
        letters = []
        issue = nil
        checking = false
        review = nil
        request = UUID()
    }

    @MainActor private func finish(_ letter: DutyLetter, request key: Request) {
        guard let person = subject, person == key.subject, key.token == request, letter == current,
              let owner = person.viewer.user, let school = person.viewer.school, !blocked, !typing else { return }
        let space = PrivateNotebook.Space(owner: owner, school: school, server: person.server)
        try? letter.acknowledge(in: space)
        acknowledged.insert(letter.id)
        letters.removeFirst()
        if letters.isEmpty { review = nil }
    }

    @MainActor private func observe(_ key: Request) async {
        guard !Task.isCancelled, key.token == request else { return }
        if bound != key.subject {
            bound = key.subject
            acknowledged = []
            letters = []
            checking = false
            issue = nil
            review = nil
        }
        guard let person = key.subject, person == subject, let profile = auth.profile,
              let owner = person.viewer.user, let school = person.viewer.school else { return }
        let space = PrivateNotebook.Space(owner: owner, school: school, server: person.server)
        acknowledged.formUnion((try? DutyLetter.read(in: space)) ?? [])
        let reviewing = review == person.viewer
        checking = reviewing
        var first = true
        while !Task.isCancelled && key.token == request && subject == person {
            do {
                let access = try await APIClient.shared.capabilities()
                guard !Task.isCancelled, key.token == request, person == subject else { return }
                var appointments = [TeamAppointment]()
                var missing = Set(access.currentTeams.filter { !$0.leader && $0.schoolId == school }.map(\.id))
                var cursors = Set<String>()
                var cursor: String?
                while !missing.isEmpty {
                    let page = try await APIClient.shared.teamAppointments(cursor: cursor)
                    guard !Task.isCancelled, key.token == request, person == subject else { return }
                    let active = page.items.filter { $0.active && $0.uid == person.uid }
                    appointments.append(contentsOf: active)
                    missing.subtract(active.map(\.teamId))
                    guard page.hasMore, let next = page.nextCursor, cursors.insert(next).inserted else { break }
                    cursor = next
                }
                let issued = DutyLetter.issued(to: profile, access: access, appointments: appointments)
                if first && reviewing {
                    letters = issued
                    if issued.isEmpty { issue = "当前没有生效的任职，请返回工作台查看最新状态。" }
                } else {
                    // Revalidate an open letter in place. Do not put an already
                    // dismissed letter back while a request is in flight.
                    let pages = Set(letters.map(\.id))
                    letters = issued.filter { pages.contains($0.id) || !acknowledged.contains($0.id) }
                }
            } catch {
                guard !Task.isCancelled, key.token == request, person == subject else { return }
                letters = []
                if review == person.viewer { issue = "暂时无法核对任职，请稍后重试。" }
            }
            checking = false
            guard issue == nil else { return }
            first = false
            do { try await Task.sleep(for: .seconds(letters.isEmpty ? 180 : 20)) } catch { return }
        }
    }
}

private struct DutyLetterPaper: View {
    let letter: DutyLetter
    let recipient: String
    let another: Bool
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var type
    @AccessibilityFocusState private var reading: Bool
    @State private var open = false

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                page.fixedSize(horizontal: false, vertical: true)
                ScrollView { page }.scrollBounceBehavior(.basedOnSize)
            }
            Button(action: finish) {
                Text(another ? "读下一封" : "收好任职信")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(UniColor.actionInk)
                    .background(UniColor.actionFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(TactileButton())
            .accessibilityIdentifier("duty.letter.done")
            .padding(.horizontal, 22).padding(.bottom, 22).padding(.top, 10)
        }
        .frame(maxWidth: 460)
        .background {
            let paper = RoundedRectangle(cornerRadius: 28, style: .continuous)
            paper.fill(UniColor.surface)
                .overlay(paper.fill(LinearGradient(colors: [UniColor.gold.opacity(0.08), .clear],
                                                   startPoint: .topLeading, endPoint: .center)))
                .overlay(paper.strokeBorder(UniColor.surface.opacity(0.85), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.14), radius: 32, y: 14)
        }
        .scaleEffect(still || open ? 1 : 0.97, anchor: .bottom)
        .offset(y: still || open ? 0 : 20)
        .onAppear {
            withAnimation(still ? nil : UniMotion.expand) { open = true }
            reading = true
        }
        .accessibilityAction(.escape, finish)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text("任职信").font(.system(.largeTitle, design: .serif, weight: .bold)).tracking(3)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($reading)
                Spacer(minLength: 0)
                if !type.isAccessibilitySize {
                    ZStack {
                        Circle().fill(UniColor.gold.opacity(0.065))
                        Circle().strokeBorder(UniColor.gold.opacity(0.50), lineWidth: 0.9)
                        Circle().inset(by: 4).stroke(UniColor.gold.opacity(0.65),
                                                    style: StrokeStyle(lineWidth: 2, dash: [1.3, 2.2]))
                        Image(systemName: "envelope.open.fill").font(.title2)
                            .foregroundStyle(UniColor.gold).rotationEffect(.degrees(9))
                    }.frame(width: 56, height: 56).accessibilityHidden(true)
                }
            }
            Rectangle().fill(UniColor.gold.opacity(0.26)).frame(height: 1)
            Text("\(recipient)，见字好。").font(.system(.body, design: .serif, weight: .medium))
            VStack(alignment: .leading, spacing: 5) {
                if !letter.organization.isEmpty {
                    Text(verbatim: letter.organization)
                        .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.secondary)
                }
                Text(verbatim: letter.position).font(.title2.bold())
                    .accessibilityIdentifier("duty.letter.position")
                if let end = letter.expiration {
                    Text(verbatim: "任期至 \(BulletinDraft.campusStamp(end))")
                        .font(.footnote).monospacedDigit().foregroundStyle(UniColor.secondary)
                        .accessibilityIdentifier("duty.letter.expiration")
                }
            }.fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 10) {
                Text("任期内，你可以").font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.secondary)
                ForEach(letter.responsibilities, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(UniColor.gold)
                            .accessibilityHidden(true)
                        Text(verbatim: item).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(letter.notice).font(.footnote).foregroundStyle(UniColor.secondary)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(UniColor.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)
    }
}
