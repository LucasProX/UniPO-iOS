import SwiftUI
import UniPOCore
import UniPOUI

enum StudyPageTarget: Equatable {
    case library, tracks(String?), route(String), practice(String), journal(String?), compare(String), comparePair(String,String)
}

@MainActor @Observable
final class StudyBook {
    private(set) var library: StudyCatalog?
    private(set) var profile: PathwayMap?
    private(set) var workspace: StudyWorkspace?
    private(set) var owner: Int64?
    private(set) var revision = 0
    private(set) var generation = UUID()
    private(set) var loading = false
    private(set) var saving = false
    var issue: String?
    var editIssue: String?
    var needsSignIn = false

    private func bundled<T: Decodable>(_ name: String) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    func load(_ auth: AuthStore, reload: Bool = false) async {
        if !reload && !loading && owner == auth.profile?.id && library != nil && profile != nil { return }
        let run = UUID()
        generation = run
        let scope = auth.authenticationRevision
        let id = auth.profile?.id
        if owner != id {
            workspace = nil
            profile = nil
            library = nil
            editIssue = nil
        }
        owner = id
        issue = nil
        loading = true
        defer { if run == generation { loading = false } }
        guard let id else {
            library = bundled("StudyTracks")
            profile = bundled("StudyGuides")
            if library == nil || profile == nil { issue = "本机指南暂时不可用" }
            return
        }
        do {
            async let catalog = APIClient.shared.studyCatalog()
            async let personal = APIClient.shared.studyWorkspace()
            async let context = APIClient.shared.pathways()
            let (tracks, plan, map) = try await (catalog, personal, context)
            guard !Task.isCancelled, generation == run, scope == auth.authenticationRevision, id == auth.profile?.id else { return }
            library = tracks
            workspace = plan
            profile = map
            revision += 1
        } catch {
            guard !Task.isCancelled, generation == run, scope == auth.authenticationRevision else { return }
            if workspace == nil {
                library = bundled("StudyTracks")
                profile = bundled("StudyGuides")
            }
            issue = error.localizedDescription + (workspace == nil ? "。当前仅有本机通用资料。" : "。保留上次读取的记录。")
        }
    }

    func save(_ auth: AuthStore, action: () async throws -> Void) async -> Bool {
        guard !saving, owner != nil, auth.profile?.id == owner, workspace != nil else { return false }
        let scope = auth.authenticationRevision
        saving = true
        editIssue = nil
        defer { saving = false }
        do {
            try await action()
            guard !Task.isCancelled, scope == auth.authenticationRevision else { return false }
            await load(auth, reload: true)
            return !Task.isCancelled && scope == auth.authenticationRevision
        } catch {
            if scope == auth.authenticationRevision && !Task.isCancelled { editIssue = error.localizedDescription }
            return false
        }
    }

    func tracks(guide: String? = nil) -> [StudyTrack] {
        guard let library else { return [] }
        let goals = profile?.directions.map(\.rawValue) ?? ["EXPLORE"]
        let tracks = library.ordered(major: profile?.major, goals: goals, focus: workspace?.preferences.focus)
        guard let guide else { return tracks }
        return tracks.filter { row in row.steps.contains { $0.guide == guide } }
    }

    func guide(_ id: String) -> PathwayTopic? { profile?.topics.first { $0.id == id } }
    func choice(_ id: String) -> StudyChoice? { library?.choices.first { $0.id == id } }
}

struct StudyHome: View {
    let page: StudyPageTarget
    @Environment(AuthStore.self) private var auth
    @State private var book = StudyBook()

    var body: some View {
        Group {
            if book.library != nil, book.profile != nil {
                VStack(spacing: 0) {
                    if let issue = book.issue {
                        Button { Task { await book.load(auth, reload: true) } } label: {
                            Label(issue + " 点击重试", systemImage: "arrow.clockwise")
                                .font(.footnote).frame(maxWidth: .infinity).padding(12)
                                .background(UniColor.paper)
                        }
                        .disabled(book.loading)
                    }
                    destination
                }
            } else if let issue = book.issue {
                UniErrorState(issue) { Task { await book.load(auth, reload: true) } }
            } else {
                UniBusy("整理成长路线…")
            }
        }
        .task(id: auth.authenticationRevision) {
            book = StudyBook()
            await book.load(auth)
        }
        .tint(studyGreen)
        .environment(\.timeZone, StudyClock.calendar.timeZone)
    }

    @ViewBuilder private var destination: some View {
        switch page {
        case .tracks(let id): StudyTracksView(book: book, guide: id)
        case .route(let id): StudyRouteView(book: book, trackID: id)
        case .practice(let id): StudyPracticeView(book: book, key: id)
        case .journal(let step): StudyJournalView(book: book, step: step)
        case .compare(let start): StudyCompareView(book: book, left: start)
        case .comparePair(let first,let second): StudyCompareView(book:book,left:first,right:second)
        case .library: StudyLibraryView(book: book)
        }
    }
}

let studyGreen = UniColor.jade

func studyTerm(_ term: Int) -> String {
    guard (0...7).contains(term) else { return "大学阶段" }
    return pathwayYear(term / 2 + 1) + (term.isMultiple(of: 2) ? "上学期" : "下学期")
}

extension StudyTrack {
    var symbol: String {
        switch id {
        case "software": return "chevron.left.forwardslash.chevron.right"
        case "research": return "atom"
        case "postgrad": return "books.vertical"
        case "design": return "paintbrush.pointed"
        case "exchange": return "globe.asia.australia"
        case "teaching": return "graduationcap"
        case "business": return "chart.bar"
        case "engineering": return "wrench.and.screwdriver"
        case "writing": return "pencil.and.outline"
        case "public": return "building.columns"
        default: return "safari"
        }
    }
}

struct StudyLoginAction: View {
    let book: StudyBook
    @Environment(AuthStore.self) private var auth
    var body: some View {
        if auth.isAuthenticated {
            Button("重新同步个人计划") { Task { await book.load(auth, reload: true) } }
                .disabled(book.loading)
        } else {
            Button("登录后继续安排") { auth.requireLogin() }
                .buttonStyle(UniAction(primary:true))
        }
    }
}
