#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

/// Private to the isolated XCUITest host. The component samples are read-only.
/// No login, simulator permissions, server, local student data or arbitrary URLs.
public struct CampusSampleGallery: View {
    private let page: Page?
    @Environment(AuthStore.self) private var auth

    public init() {
        page = SimulatorSample.current.flatMap { try? Page($0, now: Date()) }
    }

    public var body: some View {
        if let page, let sample = SimulatorSample.current, !auth.isAuthenticated,
           !auth.isSessionRecoveryPending, !auth.loginRequested {
            VStack(spacing: 0) {
                Text("青岚大学 · 本机样例 · 只读")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 5)
                    .accessibilityIdentifier("campus.sample." + sample.rawValue)
                switch page {
                case .feed(let posts): feed(posts)
                case .courses(let term, let date): courses(term, date)
                case .ballot(let items): ballots(items)
                case .guide(let stage, let topic, let question, let map): guide(stage, topic, question, map)
                case .room(let detail, let lines): room(detail, lines)
                case .market(let items): market(items)
                case .desk(let rows): desks(rows)
                }
            }
        } else {
            Text("校园样例未就绪，停止启动")
        }
    }

    private func feed(_ posts: [PostView]) -> some View {
        VStack(spacing: 0) {
            SchoolHome(panelPresented: .constant(false), search: {}).allowsHitTesting(false)
            HomeBoardPicker(board: "recommend", choose: { _ in }).allowsHitTesting(false)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(posts) { post in
                        PostCardView(post: post, onOpen: { _ in }).allowsHitTesting(false)
                    }
                }
            }.background(UniColor.paper)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DockBar(tab: .constant(.home), isAuthenticated: false, onNavigate: {}, onCompose: {},
                    onRequestAuth: { _ in }).allowsHitTesting(false)
        }
    }

    private func courses(_ term: CampusTerm, _ date: Date) -> some View {
        SchoolSheet {
            CourseBoard(sample:term,at:date)
                .navigationBarTitleDisplayMode(.inline)
        }
        .environmentObject(ToolLibrary(sampleTimetable:term))
        .allowsHitTesting(false)
    }

    private func ballots(_ items: [CampusItem]) -> some View {
        NavigationStack {
            UniDirectory {
                ForEach(items) { item in
                    CampusBallotPreview(item: item)
                }
            }

            .navigationTitle("校园投票").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func guide(_ stage: GuideStage, _ topic: PathwayTopic, _ question: GuideQuestion,
                       _ profile: PathwayMap) -> some View {
        NavigationStack {
            UniDirectory(.reading) {
                Section("大三 · 预览") {
                    CampusIllustratedHeading(artwork: "guide_year\(stage.year)", width: 108, landscape: true) {
                        Text(stage.heading).font(.title3.bold()).foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section("通用指南 · 未核实本校条件") {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(topic.guideName).font(.title3.bold())
                        GuideTimingAnswer(topic: topic, question: question, profile: profile)
                    }.padding(.vertical, 6)
                }
            }
            .navigationTitle("成长指南").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func room(_ detail: RoomDetail, _ lines: [RoomLine]) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    ForEach(lines) { line in
                        RoomBubble(line: line, detail: detail, handle: { _ in }).allowsHitTesting(false)
                    }
                }.padding(.horizontal, 14).padding(.vertical, 18)
            }
            .background(UniColor.paper)
            .navigationTitle(detail.room.title + "（\(detail.room.memberCount)）")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func market(_ items: [MarketItem]) -> some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 22) {
                    ForEach(items) { item in ProductTile(item: item).allowsHitTesting(false) }
                }.padding(16)
            }
            .navigationTitle("跳蚤市场").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func desks(_ rows: [(Capabilities, DeskLoads)]) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(rows.indices, id: \.self) { index in
                        let access = rows[index].0
                        VStack(alignment: .leading, spacing: 8) {
                            Text(access.deskTitle).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                            if access.hasDesk {
                                DutyEntry(access: access, workload: rows[index].1, open: {}, jump: { _ in })
                                    .allowsHitTesting(false)
                            } else {
                                Text("没有管理职责，「我的」不显示工作台。").font(.subheadline)
                            }
                        }
                    }
                }.padding(16)
            }
            .background(UniColor.paper)
            .navigationTitle("不同身份下的入口").navigationBarTitleDisplayMode(.inline)
        }
    }

    private enum Page {
        case feed([PostView])
        case courses(CampusTerm, Date)
        case ballot([CampusItem])
        case guide(GuideStage, PathwayTopic, GuideQuestion, PathwayMap)
        case room(RoomDetail, [RoomLine])
        case market([MarketItem])
        case desk([(Capabilities, DeskLoads)])

        init(_ sample: SimulatorSample, now: Date) throws {
            switch sample {
            case .feed: self = .feed(try CampusSampleData.feed(now: now))
            case .courses:
                let (term, date) = try CampusSampleData.courses()
                self = .courses(term, date)
            case .ballot: self = .ballot(try CampusSampleData.ballots(now: now))
            case .guide:
                guard let url = Bundle.main.url(forResource: "StudyGuides", withExtension: "json") else {
                    throw ToolIssue("未打包成长指南")
                }
                let (stage, topic, question, profile) = try CampusSampleData.guide(data: Data(contentsOf: url))
                self = .guide(stage, topic, question, profile)
            case .room:
                let (detail, lines) = try CampusSampleData.room(now: now)
                self = .room(detail, lines)
            case .market:
                guard CampusSampleData.artwork.values.allSatisfy({ UIImage(named: $0) != nil }) else {
                    throw ToolIssue("缺少集市本机图样")
                }
                self = .market(try CampusSampleData.market(now: now))
            case .desk: self = .desk(try CampusSampleData.desks(now: now))
            }
        }
    }
}
#endif
