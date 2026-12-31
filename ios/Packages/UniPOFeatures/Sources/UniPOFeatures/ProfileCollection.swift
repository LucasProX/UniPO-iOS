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
        UniDirectory {
            if current == .saved {
                Section {
                    CollectionFolders(tools:$tools,selection:$selectedFolder)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top:4,leading:0,bottom:4,trailing:0))
                }
                Section {
                    NavigationLink { ProfileCollection(start:.liked) } label: {
                        Label("我赞过的 PO",systemImage:"heart").foregroundStyle(UniColor.ink)
                    }
                }
            }
            Section(current == .saved ? "收藏的 PO":current.rawValue) {
                if owner != key || loading && entries.isEmpty {
                    UniBusy().frame(maxWidth:.infinity).padding(.vertical,20)
                } else if let failure {
                    UniErrorState(failure) { Task { await load() } }
                } else if entries.isEmpty {
                    UniFeedback(current.empty,systemImage:current == .saved ? "bookmark":"text.alignleft")
                } else {
                    ForEach(entries) { row in
                        Button { post=row } label: {
                            VStack(alignment:.leading,spacing:0) {
                                if row.status == "pending" {
                                    Label("审核中",systemImage:"hourglass").font(.caption.bold()).foregroundStyle(UniColor.gold)
                                }
                                CompactPostRow(post:row)
                            }
                        }.buttonStyle(TactileButton(scale:0.99))
                    }
                }
            }
        }
        .id(current)
        .navigationTitle(current.rawValue).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            UniChoiceBar("切换内容", selection: $current, values: Shelf.allCases) { $0.rawValue }
                .padding(.horizontal, 15).background(UniColor.surface)
        }
        .navigationDestination(item:$selectedFolder) { $0.destination.environment(auth) }
        .onChange(of:identity) { _,_ in
            post=nil
            tools=false
            selectedFolder=nil
        }
        .task(id:key) { await load() }
        .refreshable { await load() }
        .postPage($post, onReturn: { Task { await load() } })
        .navigationDestination(isPresented: $tools) {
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
