import SwiftUI
import UniPOUI
import UniPOCore

struct UserProfileLink<Label: View>: View {
    let uid: String
    let name: String?
    private let label: Label
    private let chat: ConversationOrigin?
    private let mention: (() -> Void)?
    @State private var showProfile = false

    init(uid: String, name: String? = nil, chat: ConversationOrigin? = nil,
         mention: (() -> Void)? = nil, @ViewBuilder label: () -> Label) {
        self.uid = uid
        self.name = name
        self.chat = chat
        self.mention = mention
        self.label = label()
    }

    @ViewBuilder private var trigger: some View {
        if let mention {
            label
                .contentShape(Rectangle())
                .gesture(LongPressGesture(minimumDuration: 0.4, maximumDistance: 12)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        switch result {
                        case .first(true): mention()
                        case .second: showProfile = true
                        default: break
                        }
                    })
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { showProfile = true }
                .accessibilityAction(named: "在消息中提醒这位同学") { mention() }
                .accessibilityHint("长按可在输入框中提醒这位同学")
        } else {
            Button { showProfile = true } label: { label }
                .buttonStyle(.plain)
        }
    }

    var body: some View {
        if StudentPlate.visibleUID(uid) {
            trigger
                .accessibilityLabel(name.map { "查看\($0)的主页" } ?? "查看用户主页")
                .coversChat(showProfile)
                .fullScreenCover(isPresented: $showProfile) {
                    UserProfileDestination(uid: uid, chat: chat)
                }
        } else {
            label
        }
    }
}

struct UserProfileDestination: View {
    let uid: String
    var chat: ConversationOrigin? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if auth.profile?.publicUid == uid {
                NavigationStack {
                    ProfileView()
                        .toolbar {
                            UniTopItem(placement: .topBarTrailing) { UniBarButton(.close) { dismiss() } }
                        }
                }
            } else {
                PublicProfileView(uid: uid, chat: chat)
            }
        }
        .environment(auth)

    }
}

extension AuthStore {
    var circleAccessScope: String {
        "\(authenticationRevision):\(profile?.id ?? 0):\(profile?.schoolId ?? 0):\(isRestoring):\(isSessionRecoveryPending)"
    }
    var resolvingCircleAccess: Bool { isRestoring || isSessionRecoveryPending }
}

struct CampusBlockChange {
    let uid: String
    let blocked: Bool
    let revision: UInt64

    func notify() {
        NotificationCenter.default.post(name: .unipoRelationshipsChanged, object: self)
    }
}

extension View {
    @MainActor func onCampusBlock(_ auth: AuthStore, perform: @escaping (CampusBlockChange) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .unipoRelationshipsChanged)) { note in
            guard let change = note.object as? CampusBlockChange,
                  change.revision == auth.authenticationRevision else { return }
            perform(change)
        }
    }
}

extension Notification.Name {
    static let unipoRelationshipsChanged = Notification.Name("unipo.relationships.changed")
}
