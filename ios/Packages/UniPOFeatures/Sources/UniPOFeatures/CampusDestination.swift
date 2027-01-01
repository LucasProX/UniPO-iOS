import SwiftUI
import UniPOCore
import UniPOUI

enum CampusDestination: Hashable, Identifiable {
    case market, exchange, saved, sell
    case circles, myCircles, newChannel
    case growth, tools, activities, notices, poll, campus
    case cat, dish, place, wall, letters, search, review, reports, applications, marketInquiries
    case scanner
    case link(CampusLink)

    var id: Self { self }

    /// External launches and already independent tasks own their own stack.
    /// In-app links reuse the caller's stack so an edge swipe returns one level.
    @MainActor @ViewBuilder
    var destination: some View {
        switch self {
        case .tools: ToolsHubView()
        case .activities: ActivityListView()
        case .search: SearchView()
        case .sell:
            // The editor owns cancellation while a sale is in flight. If the
            // school gate replaces it, SchoolSheet still offers a way out.
            SchoolSheet { CampusGate { MarketEditor(ownSheet: true) } }
        case .link(.post(let id)): PostByID(id: id, pushed: false)
        case .link(.activity(let id)): NavigationStack { ActivityDetailView(activityID: id) }
        case .link(.tool(let name)):
            if name == "schedule" { QuickCourseSheet() }
            else { ToolsHubView(initial: ToolKind(rawValue: name == "photos" ? "photosPDF" : name)) }
        default: SchoolSheet { page }
        }
    }

    @MainActor @ViewBuilder
    var page: some View {
        switch self {
        case .market: CampusGate { MarketBrowser() }
        case .exchange: CampusGate { ExchangeHub() }
        case .saved: CampusGate { MarketBrowser(mode: "favorites") }
        case .sell: CampusGate { MarketEditor() }
        case .circles: CampusGate { ChannelDirectory() }
        case .myCircles: CampusGate { ChannelDirectory(mode: "joined") }
        case .newChannel: CampusGate { ChannelEditor() }
        case .growth: AchievementsView()
        case .tools: ToolsHubView(pushed: true)
        case .activities: ActivityListView(pushed: true)
        case .notices: SchoolBulletinsView()
        case .poll: CampusGate { CampusBoard(kind: .poll) }
        case .cat: CampusGate { CampusBoard(kind: .cat) }
        case .dish: CampusGate { CampusBoard(kind: .dish) }
        case .place: CampusMapView()
        case .campus: CampusHubView()
        case .wall: WallTopics()
        case .letters: LetterWall()
        case .review: CampusGate { CommunityReviews() }
        case .search: SearchView(pushed: true)
        case .reports: MyReportsView()
        case .applications: GovernanceView()
        case .marketInquiries: CampusGate { SourceInbox(type: "MARKET") }
        case .scanner: CampusScanner()
        case .link(let target): open(target)
        }
    }

    @MainActor @ViewBuilder
    private func open(_ target: CampusLink) -> some View {
        switch target {
        case .reviewReceipt(let id): CampusGate { CommunityReceiptView(id: id) }
        case .reportCase(let id): CampusGate { ReportCaseDestination(caseID:id) }
        // Legacy notifications can only reopen the item through its current access checks.
        case .meetings(let id), .market(let id): CampusGate { MarketProduct(id: id) }
        case .group(let id): CampusGate { CampusGroupChat(id: id) }
        case .channel(let id): CampusGate { ChannelSpace(id: id) }
        case .resource(let circle, let file):
            CampusGate { SharedFileDestination(circle: circle, file: file) }
        case .discussion(let group, let post):
            CampusGate { ChannelThread(group: group, id: post) }
        case .post(let id): PostByID(id: id, pushed: true)
        case .entry(let id): CampusGate { CampusDetail(id: id, canReview: false) }
        case .activity(let id): ActivityDetailView(activityID: id, showsClose: false)
        case .practice(let id): CampusGate { StudyHome(page: .practice(id)) }
        case .guide(let slug): GuideByID(id: slug)
        case .bulletin(let key): CampusGate { BulletinReader(id: key) }
        case .tool(let name):
            if name == "schedule" { QuickCourseSheet(pushed: true) }
            else { ToolsHubView(initial: ToolKind(rawValue: name == "photos" ? "photosPDF" : name), pushed: true) }
        }
    }
}

extension View {
    @MainActor
    func campusPage(_ selection: Binding<CampusDestination?>, onReturn: (() -> Void)? = nil) -> some View {
        uniNavigationDestination(item: selection) { route in
            route.page.toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
        }
        .onChange(of: selection.wrappedValue) { before, after in
            if before != nil && after == nil { onReturn?() }
        }
    }
}

/// If access changes while a full page is open, never leave a blank cover
/// or keep displaying stale private data.
struct CampusPageUnavailable: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        SchoolSheet {
            UniFeedback(title, systemImage: "lock",
                description: Text("返回上一页，刷新后再试。"))
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct PostByID: View {
    let id: Int64
    let pushed: Bool
    @Environment(AuthStore.self) private var auth
    @State private var post: PostView?
    @State private var problem: String?
    @State private var loadedFor: String?
    private var key: String { "\(auth.circleAccessScope):\(id)" }

    var body: some View {
        Group {
            if let post, loadedFor == key {
                PostDetailView(post: post, pushed: pushed)
            } else if pushed {
                pending
            } else {
                SchoolSheet { pending }
            }
        }
        .task(id: key) {
            // PostDetailView revalidates on every return. Replacing it here
            // would reset the reading position and comment editor after a photo.
            guard post == nil || loadedFor != key else { return }
            await load()
        }
    }

    private var pending: some View {
        Group {
            if let problem, loadedFor == key {
                UniErrorState(problem) { Task { await load() } }
            } else { UniBusy("正在读取帖子…") }
        }
        .navigationTitle("PO 详情").navigationBarTitleDisplayMode(.inline)
    }

    private func load() async {
        let request = key
        post = nil
        problem = nil
        loadedFor = nil
        guard !auth.resolvingCircleAccess else { return }
        do {
            let result = try await APIClient.shared.post(id: id)
            guard !Task.isCancelled, request == key else { return }
            guard result.id == id else {
                problem = "这条帖子已变更，请返回刷新。"
                loadedFor = request
                return
            }
            post = result
            loadedFor = request
        } catch {
            guard !Task.isCancelled, request == key else { return }
            problem = error.localizedDescription
            loadedFor = request
        }
    }
}

extension MessageSource {
    var route: CampusDestination? {
        switch type {
        case "POST": return .link(.post(id))
        case "MARKET": return .link(.market(id))
        case "GROUP": return .link(.group(id))
        case "RESOURCE": return resourceLink.map(CampusDestination.link)
        case "CIRCLE":
            guard let circleId else { return nil }
            return .link(.discussion(circleId, id))
        default: return nil
        }
    }
    var symbol: String {
        switch type {
        case "MARKET": return "bag"
        case "GROUP": return "person.3"
        case "RESOURCE": return "doc.text"
        case "CIRCLE": return "bubble.left.and.bubble.right"
        default: return "text.bubble"
        }
    }
    var insetTone: UniInsetAccent {
        guard route != nil else { return .neutral }
        switch type {
        case "MARKET": return .peach
        case "GROUP": return .aqua
        case "POST":
            switch postKind {
            case "LETTER", "BUDDY": return .rose
            case "FOUND": return .peach
            case "LOST": return .aqua
            default: return .graphite
            }
        default: return .graphite
        }
    }
    var tint: Color { insetTone.ink }
}
