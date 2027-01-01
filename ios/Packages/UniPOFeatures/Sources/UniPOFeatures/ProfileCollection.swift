import SwiftUI
import UniPOCore
import UniPOUI

/// Load one personal shelf on demand. Recheck on return from a detail or any change of viewer.
struct ProfileCollection: View {
    enum Shelf: String, CaseIterable {
        case mine = "我的 PO", saved = "我的收藏", liked = "赞过的 PO"

        var empty: String {
            switch self {
            case .mine: return "还没有发布 PO"
            case .saved: return "还没有收藏 PO"
            case .liked: return "还没有赞过 PO"
            }
        }
    }
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var current: Shelf
    @State private var entries = [PostView]()
    @State private var request = UUID()
    @State private var owner: String?
    @State private var post: PostView?
    @State private var tools = false
    @State private var selectedFolder: CollectionFolder?
    @State private var failure: String?
    @State private var loading = false

    init(start:Shelf) { _current=State(initialValue:start) }

    private var identity: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }

    private var key: String {
        "\(identity):\(current.rawValue):\(phase == .active)"
    }

    var body: some View {
        VStack(spacing: 0) {
            UniChoiceBar("切换内容", selection: $current, values: Shelf.allCases) { $0.rawValue }
                .padding(.horizontal, 15).padding(.bottom, 6).background(UniColor.surface)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if current == .saved {
                        CollectionFolders(tools:$tools,selection:$selectedFolder)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                        Text("收藏的 PO").uniFont(16, weight: .semibold)
                            .foregroundStyle(UniColor.ink)
                            .padding(.horizontal, 19).padding(.top, 9).padding(.bottom, 12)
                            .accessibilityAddTraits(.isHeader)
                    }
                    shelfBody
                }
                .padding(.bottom, 24)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .id(current)
        }
        .background(UniColor.paper)
        .navigationTitle(current.rawValue).navigationBarTitleDisplayMode(.inline)
        .uniNavigationDestination(item:$selectedFolder) { $0.destination.environment(auth) }
        .onChange(of:identity) { _,_ in
            post=nil
            tools=false
            selectedFolder=nil
        }
        .task(id:key) { await load() }
        .refreshable { await load() }
        .postPage($post, onReturn: { Task { await load() } })
        .uniNavigationDestination(isPresented: $tools) {
            ToolsHubView(showFavorites: true, pushed: true).environment(auth)
        }
        .onReceive(NotificationCenter.default.publisher(for:.unipoRelationshipsChanged)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for:.unipoPostDeleted)) { note in
            if let id=note.object as? Int64 { entries.removeAll { $0.id == id } }
        }
        .applyingPostMetrics(auth) { change in
            entries=entries.map(change.apply).filter { row in
                switch current {
                case .mine: return true
                case .liked: return row.liked != false
                case .saved: return row.favorited != false
                }
            }
        }
    }

    @ViewBuilder private var shelfBody: some View {
        if owner != key || loading && entries.isEmpty {
            UniBusy().frame(maxWidth:.infinity).padding(.vertical,40)
        } else if let failure {
            UniErrorState(failure) { Task { await load() } }
        } else if entries.isEmpty {
            VStack(spacing: 13) {
                ServiceGlyph(current == .saved ? .bookmark : .posts, size: 34, ink: UniColor.link)
                    .frame(width: 65, height: 65)
                    .background(UniColor.link.opacity(0.07), in: Circle())
                Text(current.empty).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                Text(current == .saved ? "点 PO 里的收藏图标，以后就能在这里找到。" :
                     current == .liked ? "喜欢的校园动态会出现在这里。" : "从底栏的加号开始，记录你在校园的第一件小事。")
                    .uniFont(14).foregroundStyle(UniColor.secondary)
                    .lineSpacing(3).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24).padding(.vertical, 42)
            .frame(maxWidth: .infinity)
            .uniGroupedSurface().padding(.horizontal, 14)
            .accessibilityIdentifier("collection.empty")
        } else {
            ForEach(entries) { row in
                Button { post = row } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        if row.status == "pending" {
                            Label("审核中", systemImage: "hourglass")
                                .font(.caption.bold()).foregroundStyle(UniColor.secondary)
                        }
                        CompactPostRow(post: row)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 4)
                    .uniGroupedSurface(radius: 15)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale: 0.989))
                .accessibilityIdentifier("collection.post.\(row.id)")
                .padding(.horizontal, 14).padding(.bottom, 8)
            }
        }
    }

    @MainActor private func load() async {
        let loadedKey=key
        let token=UUID()
        request=token
        if owner != loadedKey { entries=[]; owner=loadedKey }
        loading=false
        failure=nil
        guard phase == .active, auth.isAuthenticated else { entries=[]; return }
        loading=true
        defer { if token == request { loading=false } }
        do {
            let result: [PostView]
            switch current {
            case .mine: result=try await APIClient.shared.myPosts()
            case .liked: result=try await APIClient.shared.likedPosts()
            case .saved: result=try await APIClient.shared.favoritePosts()
            }
            guard !Task.isCancelled, key == loadedKey, request == token else { return }
            entries=result
        } catch {
            guard !Task.isCancelled, key == loadedKey, request == token else { return }
            entries=[]
            failure=error.localizedDescription
        }
    }
}
