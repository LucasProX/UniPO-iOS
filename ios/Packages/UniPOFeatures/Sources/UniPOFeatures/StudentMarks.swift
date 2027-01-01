import SwiftUI
import UniPOCore
import UniPOUI

private struct StudentPlateEnvironment: EnvironmentKey {
    static let defaultValue: [String: StudentPlate] = [:]
}

extension EnvironmentValues {
    var studentPlates: [String: StudentPlate] {
        get { self[StudentPlateEnvironment.self] }
        set { self[StudentPlateEnvironment.self] = newValue }
    }
}

private struct SchoolPlates: ViewModifier {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var revision: UInt64?
    @State private var school: Int64?
    @State private var data = [String:StudentPlate]()
    let ids: [String]
    private struct Target: Equatable {
        let owner: UInt64
        let school: Int64?
        let ids: [String]
        let active: Bool
    }

    func body(content: Content) -> some View {
        let key = Target(owner:auth.authenticationRevision,school:auth.profile?.schoolId,ids:ids,
                         active:phase == .active && auth.isAuthenticated && auth.profile?.schoolId != nil)
        return content
            .environment(\.studentPlates,revision == key.owner && school == key.school && key.active ? data : [:])
            .task(id:key) {
                guard key.active, !ids.isEmpty else { data=[:]; return }
                while !Task.isCancelled {
                    let cards = (try? await APIClient.shared.nameplates(key.ids)) ?? [:]
                    guard !Task.isCancelled, phase == .active, auth.authenticationRevision == key.owner,
                          auth.isAuthenticated, auth.profile?.schoolId == key.school else { return }
                    data=cards
                    school=key.school
                    revision=key.owner
                    do { try await Task.sleep(for:.seconds(45)) } catch { return }
                }
            }
            .onChange(of:phase) { _,next in if next != .active { data.removeAll() } }
    }
}
extension View {
    func studentPlates(_ ids:[String]) -> some View { modifier(SchoolPlates(ids:ids)) }

    /// Attach an identifier only to the view that actually renders a public mark.
    /// Never include a real student's UID in a shipping accessibility identifier.
    @ViewBuilder
    func campusMarkProbe(_ value: @autoclosure () -> String) -> some View {
        #if DEBUG && UNIPO_PERSONAL && targetEnvironment(simulator)
        if TrialEnvironment.shared.offline { accessibilityIdentifier(value()) }
        else { self }
        #else
        self
        #endif
    }
}

struct StudentMarks: View {
    @Environment(\.studentPlates) private var cards
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    var uid: String
    var direct: StudentPlate? = nil
    var level = false
    var expanded = false
    var inlineRole = false

    var body: some View {
        if phase == .active, StudentPlate.visibleUID(uid), let card = direct ?? cards[uid], card.uid == uid {
            if let seal = card.seal(), let end = ActivityTime.parse(seal.expiresAt) {
                // A credential can expire while the user is looking at a single message.
                TimelineView(.explicit([Date(),end])) { clock in
                    marks(card,seal:card.seal(on:clock.date))
                }
            } else {
                marks(card,seal:nil)
            }
        }
    }

    @ViewBuilder private func marks(_ card:StudentPlate,seal:CampusCredential?) -> some View {
        if seal != nil || card.visiblePin != nil || (level && card.visibleLevel != nil) {
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:4) {
                    if let seal {
                        Image(systemName:"checkmark.seal.fill").font(.system(size:13,weight:.medium))
                            .foregroundStyle(UniColor.link)
                            .accessibilityLabel(seal.organization + "，" + seal.roleLabel + "，已认证")
                    }
                    if let pin = card.visiblePin {
                        Image(pin.art).resizable().scaledToFit().frame(width:16,height:16)
                            .saturation(0.76).accessibilityLabel(pin.title + "签到徽章")
                            .campusMarkProbe("student.pin.\(uid).\(pin.art)")
                    }
                    if level, let value = card.visibleLevel {
                        StudentLevel(value:value)
                            .campusMarkProbe("student.level.\(uid)")
                    }
                    if inlineRole, !expanded, let seal {
                        // Use the same expiry clock for the text and its seal. If the
                        // name needs the space, VoiceOver still reads the full identity.
                        ViewThatFits(in:.horizontal) {
                            Text(seal.roleLabel).uniFont(11,weight:.semibold)
                                .foregroundStyle(UniColor.link).fixedSize().accessibilityHidden(true)
                            Color.clear.frame(width:0,height:0)
                        }
                    }
                }
                .fixedSize(horizontal:!inlineRole,vertical:false)
                .animation(reduced ? nil : UniMotion.feedback,value:card.badge)
                if expanded, let seal {
                    Text(seal.organization + " · " + seal.roleLabel)
                        .font(.footnote.weight(.medium)).foregroundStyle(UniColor.link)
                    Text("认证至 " + termDate(seal.expiresAt)).font(.caption2).foregroundStyle(UniColor.secondary)
                }
            }
        }
    }
}

private struct StudentLevel: View {
    let value: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    private var ink: Color {
        switch value {
        case 60...: return Color(hex:scheme == .dark ? 0xFFCE92 : 0x995019)
        case 30...: return Color(hex:scheme == .dark ? 0xC6B5FF : 0x6340C4)
        case 10...: return Color(hex:scheme == .dark ? 0x8BE4F6 : 0x006C8A)
        default: return UniColor.link
        }
    }

    var body: some View {
        Text("Lv.\(value)")
            .font(.system(.caption2,design:.rounded,weight:.semibold)).monospacedDigit()
            .foregroundStyle(ink).padding(.horizontal,4).padding(.vertical,1)
            .background(ink.opacity(scheme == .dark ? 0.14 : 0.075),in:RoundedRectangle(cornerRadius:5,style:.continuous))
            .contentTransition(reduced ? .identity : .numericText()).animation(reduced ? nil : UniMotion.change,value:value)
            .accessibilityLabel("等级 \(value)")
    }
}

/// Keep a student's name and the marks they actually display together at every text size.
struct PostStudentName: View {
    let post: PostView
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.studentPlates) private var cards

    var body: some View {
        let uid = post.author.uid
        let visible = StudentPlate.visibleUID(uid)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:3)) : AnyLayout(HStackLayout(spacing:5))
        layout {
            UserProfileLink(uid:uid,name:post.author.nickname) {
                Text(post.author.nickname).uniFont(15,weight:.semibold).foregroundStyle(UniColor.ink)
                    .lineLimit(size.isAccessibilitySize ? nil : 1).multilineTextAlignment(.leading)
            }.disabled(!visible)
            if visible {
                if post.official == true {
                    Image(systemName:"checkmark.seal.fill").font(.caption).foregroundStyle(UniColor.link)
                        .accessibilityLabel("校园运营发布")
                } else if let card = cards[uid], card.uid == uid {
                    StudentMarks(uid:uid,direct:card,level:true).layoutPriority(1)
                }
            }
        }
    }
}

struct PassportEntry: View {
    @Environment(AuthStore.self) private var auth
    @State private var passport: SocialPassport?
    @State private var working=false
    @State private var error: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    let open: (Int) -> Void

    var body:some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:8)) : AnyLayout(HStackLayout(spacing:14))
        let done=passport?.checkedInToday == true
        return VStack(alignment:.leading,spacing:6) {
            layout {
                Button { open(0) } label: {
                    HStack(spacing:11) {
                        if let pin=passport?.currentPin {
                            Image(pin.art).resizable().scaledToFit().frame(width:43,height:43)
                                .accessibilityLabel(pin.title+"签到徽章")
                        } else {
                            Image(systemName:"rosette").font(.title2).foregroundStyle(UniColor.link)
                                .frame(width:42,height:42).background(UniColor.link.opacity(0.09),in:Circle())
                        }
                        VStack(alignment:.leading,spacing:5) {
                            HStack(spacing:6) {
                                Text("Lv.\(passport?.level ?? auth.profile?.level ?? 1)")
                                    .font(.system(.headline,design:.rounded,weight:.bold)).contentTransition(.numericText())
                                ViewThatFits {
                                    Text("我的名片").font(.subheadline.weight(.medium)).lineLimit(1).fixedSize()
                                    EmptyView()
                                }
                                Image(systemName:"chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                            }
                            if let book=passport {
                                UniMeter(value:book.ratio).tint(UniColor.link)
                                Text(book.nextLevelXp==0 ? "已满级" : "\(book.xp) / \(book.nextLevelXp) 经验")
                                    .monospacedDigit().font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("等级与徽章").font(.footnote).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.foregroundStyle(UniColor.ink).contentShape(Rectangle())
                }.buttonStyle(TactileButton(scale:0.98))
                .accessibilityIdentifier("profile.passport")
                VStack(spacing:1) {
                    Button {
                        if done || passport==nil { open(0) } else { Task { await check() } }
                    } label: {
                        Group {
                            if working { UniBusy() }
                            else {
                                Label(passport==nil ? "查看" : (done ? "已签到":"签到"),
                                      systemImage:done ? "checkmark":"calendar.badge.plus")
                            }
                        }.font(.footnote.bold()).lineLimit(1).fixedSize()
                            .padding(.horizontal,12).padding(.vertical,8)
                            .foregroundStyle(done ? UniColor.secondary:UniColor.link)
                            .background((done ? UniColor.secondary:UniColor.link).opacity(0.09),in:Capsule())
                            .frame(minHeight:44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).disabled(working)
                    if let value=passport?.streak, value>0 {
                        Text("连续 \(value) 天").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(UniColor.danger) }
        }.padding(.horizontal,16).padding(.vertical,12)
        .animation(reduced ? nil:UniMotion.change,value:passport?.currentPin?.code)
        .task(id:"\(auth.authenticationRevision)-\(phase == .active)") {
            let id=auth.profile?.publicUid
            if id != passport?.card.uid { passport=nil }
            guard phase == .active, id != nil else { return }
            let revision=auth.authenticationRevision
            if let book=try? await APIClient.shared.socialPassport(), book.card.uid==id, id==auth.profile?.publicUid,
               !Task.isCancelled, phase == .active, auth.authenticationRevision==revision {
                passport=book
            }
        }
    }

    @MainActor private func check() async {
        guard !working, let id=auth.profile?.id else { return }
        let revision=auth.authenticationRevision
        working=true; error=nil
        defer { working=false }
        do {
            let result=try await APIClient.shared.dailyCheck()
            guard auth.profile?.id == id, revision == auth.authenticationRevision, phase == .active else { return }
            guard result.checkedInToday, result.profile.id == id, result.profile.publicUid == auth.profile?.publicUid else {
                throw URLError(.cannotParseResponse)
            }
            auth.applyProfile(result.profile)
            open(result.xpGained)
        } catch {
            guard auth.profile?.id == id, revision == auth.authenticationRevision else { return }
            self.error=error.localizedDescription
        }
    }
}
