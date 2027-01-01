import SwiftUI
import UniPOUI
import UniPOCore

struct UserProfileLink<Label: View>: View {
    let uid: String
    let name: String?
    private let label: Label
    @State private var showProfile = false

    init(uid: String, name: String? = nil, @ViewBuilder label: () -> Label) {
        self.uid = uid
        self.name = name
        self.label = label()
    }

    var body: some View {
        if StudentPlate.visibleUID(uid) {
            Button { showProfile = true } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(name.map { "查看\($0)的主页" } ?? "查看用户主页")
                .coversChat(showProfile)
                .fullScreenCover(isPresented: $showProfile) {
                    UserProfileDestination(uid: uid)
                }
        } else {
            label
        }
    }
}

struct UserProfileDestination: View {
    let uid: String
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
                PublicProfileView(uid: uid)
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
