import SwiftUI
import UniPOCore
import UniPOUI

struct AllPathwayStories: View {
    let book: PathwayBook
    var sameMajor = false

    var body: some View {
        ScrollView {
            if book.map != nil {
                PathwayTimelineSection(book: book, topic: nil, sameMajor: sameMajor && book.map?.major != nil)
            } else if let failure = book.failure {
                UniErrorState(failure) { Task { await book.load() } }
            } else {
                UniLoadingState()
            }
        }
        .navigationTitle("同学经验").navigationBarTitleDisplayMode(.inline)
        .task { if book.map == nil { await book.load() } }
    }
}

struct MajorStoryEntry: View {
    @State private var showing = false
    @State private var book = PathwayBook()
    @Environment(AuthStore.self) private var auth
    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 9) {
                Label("同专业经验", systemImage:"text.book.closed").font(.subheadline.weight(.semibold))
                Text("选课、考证、实习问答").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,16).frame(minHeight:48)
        }
        .fullScreenCover(isPresented:$showing) {
            SchoolSheet { AllPathwayStories(book:book,sameMajor:true) }.environment(auth)
        }
    }
}

private struct StoryPresentation: Identifiable {
    var id: Int64 { post.id }
    let post: PostView
    let comment: Int64?
}

struct PathwayTimelineSection: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private var line: AnyLayout {
        typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:6))
                             : AnyLayout(HStackLayout(spacing:10))
    }
    let book: PathwayBook
    let topic: PathwayTopic?
    @State private var sameMajor: Bool
    @State private var year = 0
    @State private var selection = StorySelection.all
    @State private var items: [PathwayStory] = []
    @State private var cursor: String?
    @State private var working = false
    @State private var failure: String?
    @State private var requestID: UUID?
    @State private var opened: StoryPresentation?
    @State private var adopting: PathwayStory?
    @State private var writing: PathwayWriting?
    @State private var feedback: String?
    @State private var favoriting: Int64?
    @State private var favorites: [Int64: Bool] = [:]

    init(book: PathwayBook, topic: PathwayTopic?, sameMajor: Bool = false) {
        self.book = book
        self.topic = topic
        self._sameMajor = State(initialValue:sameMajor)
    }

    private var queryID: String { "\(topic?.id ?? "all"):\(sameMajor):\(year):\(selection.rawValue)" }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            filters
            Label {
                Text("按经历月份排序，学期按月份估算。报考和办理请查本校当期原文。")
                    .foregroundStyle(UniColor.secondary)
            } icon: {
                Image(systemName:"bubble.left.and.bubble.right").foregroundStyle(UniColor.violet)
            }.font(.footnote).fixedSize(horizontal:false,vertical:true)
            line {
                Button("向同学提问") { writing = .question }.buttonStyle(UniGhostButtonStyle())
                Button("分享经历") { writing = .experience }.buttonStyle(UniPrimaryButtonStyle())
            }
            if let feedback { Text(feedback).uniFont(14).foregroundStyle(UniColor.secondary) }
            ForEach(items) { story in row(story) }
            if let failure {
                UniErrorState(failure) { Task { await load(reset: items.isEmpty) } }
            } else if working {
                UniLoadingState()
            } else if items.isEmpty && cursor == nil {
                UniEmptyState(icon: "bubble.left.and.bubble.right", title: "还没有相关分享",
                              message: "试试其他年级，或写下你遇到的问题。")
            }
            if cursor != nil && !working && failure == nil {
                Button("查看更早的记录") { Task { await load(reset: false) } }.buttonStyle(UniGhostButtonStyle())
            }
        }
        .padding(16).frame(maxWidth:.infinity,alignment:.leading)
        .background(UniColor.surface,in:RoundedRectangle(cornerRadius:16))
        .task(id: queryID) { await load(reset: true) }
        .fullScreenCover(item: $opened, onDismiss: {
            favorites.removeAll()
            Task { await book.load(); await load(reset: true) }
        }) { value in PostDetailView(post: value.post, highlight: value.comment) }
        .fullScreenCover(item: $adopting) { story in
            if let guide = guide(story) { PathwayPlanEditor(book: book, topic: guide, adopting: story) }
            else { CampusPageUnavailable("成长指南已更新") }
        }
        .fullScreenCover(item: $writing) { mode in
            StoryCreation(book:book, guide:topic, question:mode == .question) { story in
                NotificationCenter.default.post(name:.unipoPostPublished,object:story.post)
                Task { await load(reset:true) }
            }
        }
    }

    private var filters: some View {
        VStack(alignment:.leading,spacing:10) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(StorySelection.allCases) { option in
                        Button { selection = option } label: {
                            Text(option.title).font(.subheadline.weight(selection == option ? .semibold : .regular))
                                .foregroundStyle(selection == option ? Color.accentColor : .secondary)
                                .padding(.horizontal,12).frame(minHeight:44)
                                .background(selection == option ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.07),in:Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(selection == option ? .isSelected : [])
                    }
                }
            }
            line {
                UniChoiceBar("经历时的年级", selection:$year, values:Array(0...4)) { pathwayYear($0) }
                    .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                if book.map?.major != nil {
                    Button { sameMajor.toggle() } label: {
                        Label("只看同专业",systemImage:sameMajor ? "checkmark.circle.fill" : "circle")
                            .frame(minHeight:44)
                    }.font(.subheadline).fixedSize(horizontal:typeSize < .xxLarge, vertical:true)
                        .accessibilityAddTraits(sameMajor ? .isSelected : [])
                }
            }
        }
    }

    private func guide(_ story: PathwayStory) -> PathwayTopic? {
        topic ?? book.map?.topics.first(where:{ $0.id == story.topic })
    }

    private func row(_ story: PathwayStory) -> some View {
        let post = story.post
        let target = guide(story)
        return VStack(alignment: .leading, spacing: 9) {
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text(post.author.nickname).font(.subheadline.weight(.medium))
                    Text("\(story.termLabel ?? pathwayYear(story.studyYear)) · \(story.happened.prefix(7)) · \(story.sameMajor ? "同专业" : "同校")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                let saved = favorites[story.id] ?? post.favorited ?? false
                Button { Task { await favorite(story, saved: saved) } } label: {
                    Image(systemName:saved ? "bookmark.fill" : "bookmark").frame(width:44,height:44)
                }.disabled(favoriting != nil).accessibilityLabel(saved ? "取消收藏" : "收藏原帖")
            }
            line {
                if story.kind == "QUESTION" {
                    Label(post.wall?.state == "SOLVED" ? "提问 · 已解决" :
                          post.wall?.state == "OPEN" ? "提问 · 待解答" : "同学提问",
                          systemImage:"questionmark.circle")
                        .foregroundStyle(post.wall?.state == "SOLVED" ? UniColor.jade : UniColor.warmLabel)
                } else {
                    Label("个人经验",systemImage:"bubble.left.and.bubble.right").foregroundStyle(UniColor.violet)
                }
                if topic == nil, let target {
                    UniNavigationLink { PathwayDetailView(book:book,topicID:target.id) } label: {
                        Label("指南 · " + target.guideName,systemImage:"book").foregroundStyle(studyGreen)
                            .multilineTextAlignment(.leading).frame(minHeight:44)
                    }
                }
            }.font(.footnote.weight(.semibold))
            Button { opened = StoryPresentation(post:post,comment:nil) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(post.title).font(.headline)
                    Text(post.content).lineLimit(4).font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }.buttonStyle(.plain)
            line {
                Label("\(post.commentTotal) 条回复",systemImage:"bubble.left").foregroundStyle(.secondary)
                    .frame(maxWidth:.infinity,alignment:.leading)
                if story.kind == "EXPERIENCE", let target, target.plan?.state != "DONE" {
                    if target.plan?.storyId == story.id {
                        Label("已加入计划", systemImage: "checkmark").foregroundStyle(UniColor.link)
                    } else { Button("用到我的计划") { adopting = story } }
                } else if let comment = post.wall?.answerId {
                    Button("看采纳的回答") { opened = StoryPresentation(post:post,comment:comment) }
                } else {
                    Button("查看讨论") { opened = StoryPresentation(post:post,comment:nil) }
                }
            }.font(.subheadline.weight(.medium)).frame(minHeight:44)
        }
    }

    private func favorite(_ story: PathwayStory, saved: Bool) async {
        guard favoriting == nil else { return }
        favoriting = story.id
        defer { favoriting = nil }
        do {
            _ = try await APIClient.shared.favoritePost(id: story.id, favorited: saved)
            favorites[story.id] = !saved
            if saved && selection == .saved { items.removeAll { $0.id == story.id } }
        } catch { feedback = error.localizedDescription }
    }

    private func load(reset: Bool) async {
        if !reset && (working || cursor == nil) { return }
        let id = UUID()
        requestID = id
        if reset { items.removeAll(); cursor = nil }
        working = true
        failure = nil
        defer { if requestID == id { working = false } }
        do {
            let page = try await APIClient.shared.pathwayStories(topic: topic?.id ?? "all", sameMajor: sameMajor, cursor: cursor, mode: selection, year: year)
            guard requestID == id && !Task.isCancelled else { return }
            let seen = Set(items.map(\.id))
            items += page.items.filter { !seen.contains($0.id) }
            cursor = page.nextCursor
        } catch {
            if requestID == id && !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}

private enum PathwayWriting: String, Identifiable {
    case question, experience
    var id: String { rawValue }
}

struct StoryCreation: View {
    let book: PathwayBook
    let guide: PathwayTopic?
    let question: Bool
    let saved: (PathwayStory) -> Void
    @State private var chosen: PathwayTopic?
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let selected = guide ?? chosen {
            PathwayComposer(topic:selected,year:book.map?.draftYear,question:question,onSaved:saved)
        } else {
            NavigationStack {
                let visible = (book.map?.topics ?? []).filter {
                    search.isEmpty || ($0.title + $0.groupName + $0.value).localizedCaseInsensitiveContains(search)
                }
                WritingSurface {
                    if visible.isEmpty {
                        UniEmptyState(icon:"book",title:"没找到相关主题",actionTitle:"清空搜索") { search = "" }
                    } else {
                        WritingCard {
                            ForEach(visible) { row in
                                if visible.first?.id != row.id { Divider() }
                                Button { chosen = row } label: {
                                    HStack(spacing:14) {
                                        VStack(alignment:.leading,spacing:5) {
                                            Text(row.groupName).font(.caption).foregroundStyle(UniColor.tertiary)
                                            Text(row.title).font(.body.weight(.semibold)).foregroundStyle(UniColor.ink)
                                            Text(row.value).font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                                                .foregroundStyle(UniColor.secondary)
                                        }.frame(maxWidth:.infinity,alignment:.leading)
                                        Image(systemName:"chevron.right").font(.footnote.weight(.semibold))
                                            .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
                                    }.multilineTextAlignment(.leading).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityIdentifier("story.topic.\(row.id)")
                            }
                        }
                    }
                }
                .uniSearchBar(text: $search, prompt: "搜索指南")
                .navigationTitle(question ? "你想问什么？" : "选择分享主题")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } } }
            }
        }
    }
}

struct ReopenStory: View {
    let slug: String
    let question: Bool
    @State private var book = PathwayBook()

    var body: some View {
        Group {
            if let topic = book.map?.topics.first(where: { $0.id == slug }) {
                PathwayComposer(topic:topic,year:book.map?.draftYear,question:question) { story in
                    NotificationCenter.default.post(name:.unipoPostPublished,object:story.post)
                }
            } else {
                SchoolSheet {
                    Group {
                        if let message = book.failure { UniErrorState(message) { Task { await book.load() } } }
                        else if book.map == nil { UniLoadingState() }
                        else { Text("指南已不可见，草稿仍保存在本机。") }
                    }.navigationTitle("恢复草稿").navigationBarTitleDisplayMode(.inline)
                }
            }
        }.task { await book.load() }
    }
}

struct PathwayComposer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthStore.self) private var auth
    let topic: PathwayTopic
    let onSaved: (PathwayStory) -> Void
    let fromChecklist: Bool
    @State private var draft: StoryDraft
    @State private var stored: StoryDraft.Row?
    @State private var page: CampusEditorSession?
    @State private var working = false
    @State private var failure: String?
    @State private var writeFailure: String?
    @State private var posted = false
    @State private var ready = false
    @State private var restoredOwnDraft = false

    init(topic: PathwayTopic, year: Int?, question: Bool, initial: StoryDraft? = nil, onSaved: @escaping (PathwayStory) -> Void) {
        self.topic = topic
        self.onSaved = onSaved
        let proposed = initial.flatMap { $0.topic == topic.id && $0.question && question ? $0 : nil }
        fromChecklist = proposed != nil
        _draft = State(initialValue: proposed ?? StoryDraft(topic:topic.id,question:question,year:year ?? 0))
    }

    private var active: Bool { page?.isActive(page,in:auth) == true }

    @State private var publication: SentPublication?

    var body: some View {
        if let publication { PublicationLanding(receipt: publication) }
        else { editorPage }
    }

    private var editorPage: some View {
        NavigationStack {
            WritingSurface {
                if restoredOwnDraft {
                    Label("已恢复未发布的提问，保留了你的原稿。",systemImage:"doc.on.doc")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                storyPaper
                storyContext
                Text(draft.question ? "同步发布到本校校园墙。你可以采纳一条回复。" :
                    "同步发布到本校校园墙。时间线只显示月份和年级，请隐去姓名和私人联系方式。")
                    .font(.footnote).foregroundStyle(UniColor.secondary).padding(.horizontal,5)
                if draft.title.utf16.count > 100 || draft.postText.utf16.count > 4000 {
                    Text("标题最多 100 字，正文最多 4000 字。").foregroundStyle(UniColor.danger)
                }
                if let failure { Text(failure).foregroundStyle(UniColor.danger) }
                if let writeFailure { Text(writeFailure).foregroundStyle(UniColor.danger) }
            }
            .disabled(working || !ready || !active)
            .navigationTitle(draft.question ? "向同学提问" : "分享经历")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(working) }
                UniTopItem(placement:.confirmationAction) {
                    Button("发布") { Task { await post() } }.disabled(working || !draft.canPost || !ready || !active || posted || writeFailure != nil)
                }
            }
            .interactiveDismissDisabled(working)
        }
        .onAppear { restore() }
        .onDisappear { page = nil }
        .onChange(of:auth.authenticationRevision) { _, _ in
            guard page != nil else { return }
            page = nil
            dismiss()
        }
        .onChange(of:draft) { _,_ in save() }
    }

    private var storyPaper:some View {
        WritingCard(.peach) {
            WritingLabel(draft.question ? "questionmark.bubble.fill" : "bookmark.fill",topic.title,.peach)
            TextField(draft.question ? "写下你的问题" : "给这段经历起个标题",text:$draft.title,axis:.vertical)
                .font(.title2.bold()).lineLimit(1...4).accessibilityIdentifier("story.title")
            Divider()
            TextField(draft.question ? "查过哪些资料？卡在哪一步？" : "从第一步说起。你是怎么准备的，后来又做了什么？",
                      text:$draft.content,axis:.vertical)
                .font(.body).lineSpacing(4).lineLimit(5...16).accessibilityIdentifier("story.content")
            if !draft.question {
                optionalLine("难点", "哪一步最容易走弯路？", $draft.obstacle)
                optionalLine("结果", "最后怎么样了？", $draft.result)
                optionalLine("建议", "适合谁，有哪些前提？", $draft.audience)
            }
            UniWritingMeter("正文",text:draft.postText,limit:4000,quiet:true)
                .frame(maxWidth:.infinity,alignment:.trailing)
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    private func optionalLine(_ title:String, _ placeholder:String, _ text:Binding<String>) -> some View {
        let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) :
            AnyLayout(HStackLayout(alignment:.firstTextBaseline,spacing:12))
        return VStack(alignment:.leading,spacing:8) {
            Divider()
            line {
                Text(title).font(.subheadline.weight(.semibold))
                    .foregroundStyle(UniColor.secondary).fixedSize()
                TextField(placeholder, text:text,axis:.vertical).font(.subheadline)
                    .lineLimit(1...7).frame(minHeight:42)
                    .accessibilityLabel(title+"（选填）")
            }
        }
    }

    private var storyContext:some View {
        WritingCard {
            WritingLabel("graduationcap",draft.question ? "当前年级" : "经历时的年级")
            UniChoiceBar("年级",selection:$draft.year,values:Array(1...4)) { pathwayYear($0) }
                .accessibilityIdentifier("pathway.editor.year")
            if draft.year == 0 {
                Text("选好年级即可发布，无需补填入学年份。").font(.footnote).foregroundStyle(.secondary)
            }
            if !draft.question {
                Divider()
                UniDateField("经历时间",selection:$draft.happened,in:...Date(),displayedComponents:.date)
                    .environment(\.timeZone,StudyClock.calendar.timeZone)
            }
        }
    }

    private func restore() {
        guard !ready, let ticket = CampusEditorSession(auth) else { return }
        page = ticket
        do {
            stored = try StoryDraft.entries(ticket.space,notes:.shared).first { $0.value.topic == topic.id && $0.value.question == draft.question }
            if let stored {
                draft = stored.value
                draft.year = StoryDraft.selectableYear(draft.year)
                restoredOwnDraft=fromChecklist
            }
            ready = true
            if stored == nil && fromChecklist { save() }
        } catch { failure = "本机草稿暂时无法读取，请稍后重试。" }
    }

    private func save() {
        guard ready, !posted, !working, let page, active else { return }
        do {
            stored = try draft.persist(space:page.space,notes:.shared,previous:stored)
            writeFailure = nil
        } catch { writeFailure = "暂时无法保存草稿。请先复制正文，并检查可用空间或其他窗口中的修改。" }
    }

    private func post() async {
        guard !working, !posted, draft.canPost, ready, let ticket = page, active else { return }
        save()
        guard let stored, writeFailure == nil else { return }
        working = true
        defer { if ticket.isActive(page,in:auth) { working = false } }
        do {
            let story = try await APIClient.shared.sharePathwayStory(topic: topic.id, key: stored.value.intent,
                question: draft.question, studyYear: draft.year, happened: draft.happened, title: draft.title,
                content: draft.postText, expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            guard ticket.isActive(page,in:auth) else { return }
            guard story.id > 0, story.topic == topic.id, story.post.id > 0,
                  story.post.author.id == auth.profile?.id else { throw ToolIssue("未能核对这次发布，请先查看我的 PO。") }
            try? PrivateNotebook.shared.remove(stored,space:ticket.space,shelf:.experiences)
            posted = true
            publication = SentPublication(post: story.post, in: auth)
            onSaved(story)
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            failure = error.localizedDescription
        }
    }
}
