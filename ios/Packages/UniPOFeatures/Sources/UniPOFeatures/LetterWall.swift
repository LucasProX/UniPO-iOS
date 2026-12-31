import SwiftUI
import UniPOCore
import UniPOUI

struct LetterWall: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    var box: LetterBox = .recent
    @State private var stamp: LetterStamp?
    @State private var list = PostPreviewList()
    private var rows: [PostView] { list.page.rows }
    @State private var selected: PostView?
    @State private var mailbox: LetterBox?
    @State private var writing = false
    @State private var resume = false
    @State private var drawn: Int64?
    @State private var canReview = false
    private let ink = UniColor.link
    private var scope: String { "\(auth.postListScope):\(stamp?.id ?? ""):\(box.rawValue)" }
    private var labels: [String] { ["全部"] + LetterStamp.allCases.map(\.rawValue) }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                if box == .recent {
                    Button(action:write) { MailLandscape() }
                        .buttonStyle(TactileButton()).accessibilityLabel("写一封信")
                        .accessibilityHint("公开署名，审核后刊登")
                        .padding(.horizontal,18)
                    UniColor.mist.frame(height:0.5).padding(.leading,18)
                }
                Section {
                    ForEach(rows) { row in
                        PostCardView(post: row, inMailbox: true, onOpen: { selected = $0 }, onCircleReturn: list.returned)
                    }
                    pagination
                } header: {
                    VStack(spacing: 2) {
                        StripPicker(labels: labels, selected: stamp?.id ?? "全部", tint: ink, textOnly: true) {
                            let next = LetterStamp(rawValue:$0)
                            withAnimation(reduced ? nil : UniMotion.change) { stamp = next }
                        }
                        UniColor.mist.frame(height:0.5)
                    }
                    .background(UniColor.surface)
                }
            }.padding(.bottom, 25)
        }
        .tint(UniColor.link)
        .navigationTitle(box.title).navigationBarTitleDisplayMode(.inline)
        .toolbar { UniTopGroup(placement: .topBarTrailing) { menu } }
        .postPage($selected, onReturn: list.returned)
        .navigationDestination(item: $mailbox) { target in
            CampusGate { LetterWall(box: target) }
        }
        .fullScreenCover(isPresented: $writing) {
            ComposeSheet(initialTags: [LetterStamp.topic], initialStamp: stamp).environment(auth)
        }
        .onChange(of: auth.loginRequested) { _, pending in
            guard !pending, resume else { return }
            resume = false
            if auth.isAuthenticated { writing = true }
        }
        .refreshable { await fetch() }
        .task(id: "\(auth.circleAccessScope):\(phase == .active)") {
            canReview = false
            let viewer = auth.circleAccessScope
            guard phase == .active, !auth.resolvingCircleAccess, auth.isAuthenticated, box == .recent,
                  let access = try? await APIClient.shared.capabilities(),
                  viewer == auth.circleAccessScope, !Task.isCancelled else { return }
            canReview = access.atSchool("letter.review",auth.profile?.schoolId)
        }
        .modifier(PostPreviewMonitor(list: list, scope: scope) { await fetch(automatic: true) })
        .onChange(of: scope) { _, _ in
            selected = nil
            drawn = nil
        }
        .applyingPostMetrics(auth) { change in
            if let i = rows.firstIndex(where:{ $0.id == change.post }) {
                let entry = change.apply(rows[i])
                if box == .saved && entry.favorited != true { list.page.remove(entry.id) }
                else { list.page.update(entry) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostUpdated)) { note in
            guard let entry = note.object as? PostView else { return }
            if !entry.isLetter || (stamp != nil && entry.stamp != stamp) || entry.status == "pending" ||
                (box == .saved && entry.favorited != true) {
                list.page.remove(entry.id)
            } else { list.update(entry) }
        }
    }

    @ViewBuilder private var menu: some View {
        if canReview {
            NavigationLink("审核") { LetterDeskView() }.tint(ink)
        }
        if list.scope == scope && !rows.isEmpty {
            Button {
                let another = rows.filter { $0.id != drawn }
                selected = (another.isEmpty ? rows : another).randomElement()
                drawn = selected?.id
            } label: { Image(systemName: "shuffle") }.accessibilityLabel("随机读一封").tint(ink)
        }
        if box == .recent {
            UniMenu {
                UniMenuOption("我寄出的", systemImage: "paperplane") { mailbox = .mine }
                UniMenuOption("我收藏的", systemImage: "bookmark") { mailbox = .saved }
                UniMenuOption("写一封信", systemImage: "pencil.line") { write() }
            } label: { Image(systemName: "ellipsis") }.accessibilityLabel("我的信箱")
        } else {
            Button(action: write) { Image(systemName: "pencil.line") }.accessibilityLabel("写一封").tint(ink)
        }
    }

    @ViewBuilder private var pagination: some View {
        if list.page.loading {
            UniBusy().padding()
        } else if let problem = list.page.error {
            VStack(spacing: 10) {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await fetch(more: list.page.cursor != nil) } }
            }.padding()
        } else if rows.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "envelope.open").font(.largeTitle).foregroundStyle(ink.opacity(0.8))
                Text(box == .saved ? "还没有收藏的信" : "这里还没有来信").font(.headline)
                if stamp != nil {
                    Button("查看全部") { stamp = nil }
                } else if box == .mine {
                    Text("待审核的来信可在我的 PO 查看").font(.footnote).foregroundStyle(.secondary)
                } else if box == .recent { Button("写下第一封信", action: write) }
            }.padding(.vertical, 55)
        } else if list.page.cursor != nil {
            Button("读更多来信") { Task { await fetch(more: true) } }.tint(ink).padding()
        }
    }

    private func write() {
        if auth.isAuthenticated { writing = true } else { resume = true; auth.requireLogin() }
    }
    private func fetch(automatic: Bool = false, more: Bool = false) async {
        let selection = stamp
        await list.load(scope, automatic: automatic, more: more) { cursor in
            try await APIClient.shared.letters(box: box, stamp: selection, cursor: cursor)
        }
    }
}
