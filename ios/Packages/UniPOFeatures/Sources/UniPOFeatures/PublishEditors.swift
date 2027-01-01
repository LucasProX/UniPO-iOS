import SwiftUI
import UniPOCore
import UniPOUI

struct PublishStory: View {
    let sent: () -> Void
    @State private var book = PathwayBook()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let topics = book.map?.topics, !topics.isEmpty {
                StoryCreation(book:book,guide:nil,question:false) { story in
                    sent()
                    NotificationCenter.default.post(name:.unipoPostPublished,object:story.post)
                }
            } else {
                SchoolSheet {
                    Group {
                        if let error = book.failure {
                            UniErrorState(error) { Task { await book.load() } }
                        } else if book.map != nil {
                            UniErrorState("暂时没有可以分享的指南") { Task { await book.load() } }
                        } else {
                            UniLoadingState()
                        }
                    }.navigationTitle("分享经验").navigationBarTitleDisplayMode(.inline)
                }
            }
        }.task { await book.load() }
    }
}

struct ChannelPostPicker: View {
    let sent: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var groups = CommunityList<CampusCircle>()
    @State private var picked: CampusCircle?
    @State private var query = ""
    @State private var revision = 0
    @State private var published = false
    @State private var previousSearch: String?
    private var criteria: String { "\(auth.circleAccessScope)-\(query)" }
    private var key: String { "\(revision)-\(criteria)" }

    var body: some View {
        SchoolSheet {
            picker.uniNavigationDestination(item:$picked) { group in
                ChannelComposer(group:group) { _ in
                    published = true
                    sent()
                }
            }
        }
        .onChange(of:picked) { old, next in
            if old != nil && next == nil && published { dismiss() }
        }
        .onChange(of:auth.circleAccessScope) { _,_ in
            groups.clear()
            picked = nil
            dismiss()
        }
        .onReceive(NotificationCenter.default.publisher(for:.channelsChanged)) { note in
            if let left = note.object as? Int64, left == picked?.id { picked = nil }
            revision += 1
        }
        .onCampusBlock(auth) { _ in groups.clear(); revision += 1 }
    }

    private var picker: some View {
        ScrollView {
            LazyVStack(spacing:0) {
                ForEach(groups.rows.filter(\.joined)) { group in
                    Button { picked = group } label: {
                        HStack(spacing:12) {
                            DirectoryPortrait(group:group, size:52)
                            VStack(alignment:.leading,spacing:4) {
                                Text(group.name).font(.headline).foregroundStyle(.primary)
                                Text("\(group.memberCount) 位成员 · \(group.topicCount) 个话题")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"square.and.pencil").font(.title3).foregroundStyle(group.accent)
                        }.padding(.vertical,12).contentShape(Rectangle())
                    }.buttonStyle(TactileButton(scale:0.98))
                    Divider().padding(.leading,64)
                }
                CommunityFooter(page:groups,empty:query.isEmpty ? "加入兴趣圈后，就能在这里写话题" : "没有相符的兴趣圈",
                                icon:"person.3") { await load(more:$0) }
                UniNavigationLink { ChannelDirectory() } label: {
                    Label("发现兴趣圈",systemImage:"safari").frame(minHeight:48)
                }
            }.padding(.horizontal,18)
        }
        .navigationTitle("选择兴趣圈").navigationBarTitleDisplayMode(.inline)
        .uniSearchBar(text: $query, prompt: "搜索已加入的兴趣圈")
        .scrollDismissesKeyboard(.immediately)
        .task(id:key) {
            let changed = criteria != previousSearch
            previousSearch = criteria
            if changed { groups.clear() }
            if changed && !query.isEmpty { try? await Task.sleep(for:.milliseconds(240)) }
            if !Task.isCancelled { await load(keepingPages:!changed) }
        }
        .refreshable { await load() }
    }

    private func load(more:Bool = false, keepingPages:Bool = false) async {
        guard auth.isAuthenticated, !auth.resolvingCircleAccess, !Task.isCancelled, !more || previousSearch == criteria else { return }
        let scope = key, search = query.channelText
        await groups.reload(more:more, preservingWindow:keepingPages) { cursor in
            guard search.utf16.count <= 60 else { throw ToolIssue("搜索词最多 60 字") }
            let rows = try await APIClient.shared.campusCircles("joined",text:search,cursor:cursor)
            guard scope == key, !Task.isCancelled else { throw CancellationError() }
            guard rows.items.allSatisfy(\.joined) else { throw ToolIssue("圈子成员状态已改变，请重试") }
            return rows
        }
    }
}
