import SwiftUI
import UniPOCore
import UniPOUI

private enum PracticeSheet: String, Identifiable {
    case schedule, finish
    var id:String { rawValue }
}

struct StudyPracticeView: View {
    let book: StudyBook
    let key: String
    @Environment(AuthStore.self) private var auth
    @State private var sheet: PracticeSheet?
    @State private var editor: StudyEditorRef?
    @State private var pending: StudyState?
    @State private var tool: ToolKind?

    private var status: StudyProgress? { book.workspace?.status(key) }
    private var state: StudyState { status?.state ?? .none }

    var body: some View {
        Group {
            if let item = book.library?.step(key) {
                ScrollView {
                    VStack(alignment:.leading,spacing:18) {
                        intro(item)
                        if state == .active { arrangement }
                        if state == .skipped { Text("你暂时跳过了这一步，可以重新安排。").foregroundStyle(.secondary) }
                        if let work = book.workspace { history(work) }
                        links(item)
                        if let issue = book.editIssue { Text(issue).foregroundStyle(UniColor.danger).font(.footnote) }
                    }.padding(18)
                }
                .refreshable { await book.load(auth,reload:true) }
                .safeAreaInset(edge:.bottom) { actions(item) }
                .toolbar {
                    UniTopItem(placement:.topBarTrailing) {
                        if book.workspace != nil { menu(item) }
                    }
                }
                .fullScreenCover(item:$sheet) { page in
                    if page == .schedule {
                        PracticeScheduleSheet(book:book,item:item,status:status)
                    } else {
                        PracticeFinishSheet(book:book,item:item,status:status)
                    }
                }
                .fullScreenCover(item:$editor) { ref in StudyRecordSheet(book:book,ref:ref) }
                .fullScreenCover(item:$tool) { pick in ToolsHubView(initial:pick) }
                .uniConfirmationDialog("确认更改这项练习？",isPresented:Binding(get:{ pending != nil },set:{ if !$0 { pending = nil } }),
                                    titleVisibility:.visible,presenting:pending) { target in
                    Button(target == .none ? "清除安排和成果" : target == .skipped ? "暂时跳过" : "继续练习",
                           role:target == .none ? .destructive : nil) { change(item,target) }
                    Button("取消",role:.cancel) {}
                } message: { target in
                    Text("对应的练习排期和提醒会取消。每日记录仍保留。" + (target == .none ? "成果文字也会被清除。" : "已有成果仍保留。"))
                }
            } else {
                UniFeedback("暂时找不到这项练习",systemImage:"map",description:Text("请回到成长路线选择其他练习。"))
            }
        }
        .navigationTitle("成长练习").navigationBarTitleDisplayMode(.inline)
        .tint(studyGreen).environment(\.timeZone,StudyClock.calendar.timeZone)
    }

    private func intro(_ item: StudyStep) -> some View {
        VStack(alignment:.leading,spacing:16) {
            if let track = book.library?.tracks.first(where:{ $0.id == item.trackID }) {
                UniNavigationLink {
                    StudyRouteView(book:book,trackID:track.id)
                } label: {
                    Label(track.name + "  ·  " + studyTerm(item.term),systemImage:track.symbol)
                        .font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                }
            }
            Text(item.title).font(.title.bold())
            Text(item.task).lineSpacing(6)
            VStack(alignment:.leading,spacing:9) {
                Label(state == .done ? "我的成果" : "试着留下",systemImage:state == .done ? "checkmark.circle" : "flag")
                    .font(.subheadline.bold()).foregroundStyle(studyGreen)
                Text(state == .done ? (status?.outcome ?? "已完成这项练习") : item.proof)
                    .textSelection(.enabled).lineSpacing(4)
                if let ended = status?.completedAt {
                    Text(ActivityTime.short(ended) + " 记录完成").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(studyGreen.opacity(0.09),in:RoundedRectangle(cornerRadius:15))
        }
    }

    private var arrangement: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("我的安排").font(.headline)
                Spacer()
                Button("编辑") { present(.schedule) }
            }
            if let intention = status?.intention { Text(intention) }
            if let block = status?.obligation {
                Label(block.start.formatted(date:.abbreviated,time:.shortened),systemImage:"calendar")
                if block.end < Date() {
                    Text("这个时段已结束，可以记录收获或另找时间继续。").font(.footnote).foregroundStyle(.secondary)
                }
            } else { Text("暂未排期").foregroundStyle(.secondary) }
        }
    }

    private func history(_ work: StudyWorkspace) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Divider()
            HStack {
                Text("练习记录").font(.headline)
                Spacer()
                UniNavigationLink("全部记录") { StudyJournalView(book:book,step:key) }.font(.subheadline)
            }
            if let total = work.totals.first(where: { $0.id == key }) {
                Text("累计 \(total.days) 天  ·  \(total.minutes) 分钟").font(.footnote.bold()).foregroundStyle(studyGreen)
                ForEach(work.recent.filter { $0.step == key }.prefix(2)) { row in
                    Button {
                        editor = StudyEditorRef(step:key, day:row.day)
                    } label: { StudyLogLine(book:book,row:row,showTitle:false) }.buttonStyle(.plain)
                }
            } else {
                Text("写下做了什么、卡在哪里，记录仅自己可见。").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func links(_ item:StudyStep) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Divider()
            if let topic = book.guide(item.guide) {
                UniNavigationLink {
                    StudyReader(book:book,topic:topic)
                } label: {
                    Label(book.workspace == nil ? "阅读对应指南" : "查看指南与同专业经验",systemImage:"book")
                        .frame(minHeight:44)
                }
            }
            if ["career","internship","resume","interview"].contains(item.guide) {
                Button { tool = .jobs } label: { Label("投递与面试记录",systemImage:"briefcase").frame(minHeight:44) }
            }
            if let text = status?.outcome, !text.isEmpty {
                UniNavigationLink {
                    ToolResume(project:item.title + "\n" + text).navigationTitle("简历制作")
                } label: { Label("将成果带入简历",systemImage:"doc.text").frame(minHeight:44) }
            }
            if status?.scheduled != nil {
                Button("取消排期，保留练习") { pending = .active }.frame(minHeight:44)
            } else if book.workspace != nil && state != .active && state != .done {
                Button("先记为进行中") { change(item,.active) }.frame(minHeight:44)
            }
        }
        .font(.body.weight(.medium))
        .disabled(book.saving)
    }

    private func actions(_ item:StudyStep) -> some View {
        HStack(spacing:12) {
            if let work = book.workspace {
                Button { editor = StudyEditorRef(step:key, day:work.today) } label: {
                    Label("记一次",systemImage:"square.and.pencil")
                }.buttonStyle(UniAction())
                let complete = state == .active || state == .done
                Button { present(complete ? .finish : .schedule) } label: {
                    Text(complete ? (state == .done ? "编辑成果" : "记录完成") : "找个空档")
                        .frame(maxWidth:.infinity)
                }.buttonStyle(UniAction(primary:true))
            } else { StudyLoginAction(book:book) }
        }
        .controlSize(.large).disabled(book.saving).padding(.horizontal,16).padding(.vertical,10)
        .frame(maxWidth:.infinity).background(UniColor.surface)
    }

    private func menu(_ item:StudyStep) -> some View {
        UniMenu {
            if state == .done {
                UniMenuOption("撤回完成，继续练习") { pending = .active }
            } else {
                UniMenuOption(state == .active ? "调整时间" : "安排练习") { present(.schedule) }
                UniMenuOption("标记完成") { present(.finish) }
                if state != .skipped { UniMenuOption("暂时跳过") { pending = .skipped } }
            }
            if state != .none { UniMenuOption("清除练习安排和成果",role:.destructive) { pending = StudyState.none } }
        } label: { UniBarGlyph(.more, size: 20) }
        .accessibilityLabel("练习选项")
        .disabled(book.saving)
    }

    private func present(_ page:PracticeSheet) {
        book.editIssue = nil
        sheet = page
    }

    private func change(_ item:StudyStep,_ state:StudyState) {
        let snapshot = status
        Task {
            _ = await book.save(auth) {
                _ = try await APIClient.shared.updateStudy(step:item, previous:snapshot, state:state)
            }
        }
    }
}

private struct PracticeFinishSheet: View {
    let book: StudyBook
    let item: StudyStep
    let status: StudyProgress?
    @State private var proof: String
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss

    init(book:StudyBook,item:StudyStep,status:StudyProgress?) {
        self.book = book
        self.item = item
        self.status = status
        _proof = State(initialValue:status?.outcome ?? "")
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text(item.title).font(.headline)
                    Text(item.proof).font(.subheadline).foregroundStyle(.secondary)
                }
                Section {
                    TextField("做法、遇到的问题和能验证的结果", text:$proof, axis:.vertical)
                        .lineLimit(5...14)
                } header: { Text("我做到了什么   \(proof.utf16.count) / 600") }
                footer: { Text("标记完成会取消这次练习的排期和提醒，成果只在自己的档案内可见。") }
                if let issue = book.editIssue { Text(issue).foregroundStyle(UniColor.danger) }
            }
            .navigationTitle("记录成果").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                UniTopItem(placement:.confirmationAction) {
                    Button(proof.isEmpty ? "只标记完成" : "保存") {
                        Task {
                            if await book.save(auth,action:{
                                _ = try await APIClient.shared.updateStudy(step:item,previous:status,state:.done,outcome:proof)
                            }) { dismiss() }
                        }
                    }.disabled(book.saving || proof.utf16.count > 600)
                }
            }
        }
        .interactiveDismissDisabled(book.saving)
        .tint(studyGreen)
    }
}
