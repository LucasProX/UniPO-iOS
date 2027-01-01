import SwiftUI
import UniPOCore
import UniPOUI

struct StudyLibraryView: View {
    let book: StudyBook
    @State private var search = ""
    @State private var group = "全部"

    var body: some View {
        let rows = book.profile?.topics ?? []
        let categories = ["全部"] + Set(rows.map(\.groupName)).sorted()
        let question=GuideQuestion(search)
        let matching = rows.filter { ($0.groupName == group || group == "全部") && $0.matches(search,parsed:question) }
        UniDirectory(.reading) {
            if book.workspace == nil {
                Section {
                    Text("通用资料供你了解方向。开放时间和个人资格请查看本校当期通知。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    StudyLoginAction(book:book)
                }
            }
            Section {
                UniSelectionField("指南类别", selection:$group, categories.map { ($0,$0) })
            }
            if question.hasAnswer && group == "全部" { GuideSearchSection(book:book,text:search,expanded:true) }
            else {
                ForEach(matching) { row in
                    UniNavigationLink {
                        StudyReader(book:book, topic:row)
                    } label: {
                        VStack(alignment:.leading, spacing:7) {
                            Text(row.title).font(.headline)
                            Text(book.choice(row.id)?.question ?? row.value)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical,6)
                    }
                    .accessibilityIdentifier("study.guide." + row.id)
                }
                if matching.isEmpty { UniFeedback.search(text:search) }
            }
        }
        .uniSearchBar(text: $search, prompt: "四六级、教资、实习…")
        .navigationTitle("成长指南").navigationBarTitleDisplayMode(.inline)
    }
}

struct StudyReader: View {
    let book: StudyBook
    let topic: PathwayTopic
    var body: some View {
        if book.workspace != nil {
            GuideByID(id:topic.id)
        } else {
            UniDirectory(.reading) {
                Section {
                    Text(topic.title).font(.title2.bold())
                    Text(topic.value)
                    if let choice = book.choice(topic.id) {
                        Text(choice.question).font(.headline).foregroundStyle(studyGreen)
                    }
                } footer: {
                    Text("通用资料，未核实本校办理条件")
                }
                Section("适合谁") { Text(topic.audience) }
                Section("什么时候准备") { Text(topic.timing) }
                Section("怎么开始") {
                    ForEach(Array(topic.steps.enumerated()),id:\.offset) { n, line in
                        HStack(alignment:.top) {
                            Text("\(n+1)").font(.callout.bold()).foregroundStyle(studyGreen)
                            Text(line)
                        }
                    }
                }
                Section("取舍与替代") { Text(topic.tradeoff) }
                Section("核对渠道") { Text(topic.reference) }
                Section {
                    UniNavigationLink("和其他选项比较") { StudyCompareView(book:book,left:topic.id) }
                    UniNavigationLink("看相关练习") { StudyTracksView(book:book,guide:topic.id) }
                    StudyLoginAction(book:book)
                }
            }
            .navigationTitle(topic.guideName).navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct StudyCompareView: View {
    let book: StudyBook
    @State private var left: String
    @State private var right = ""
    @State private var side: Int?
    @Environment(\.dynamicTypeSize) private var size

    init(book: StudyBook, left: String, right: String = "") {
        self.book = book
        _left = State(initialValue:left)
        _right = State(initialValue:right == left ? "" : right)
    }

    private func secondary(at now: Date) -> PathwayTopic? {
        let related = book.choice(left)?.related ?? []
        if let next = book.guide(right), next.id != left { return next }
        if left == "cet4", let coding = book.guide("coding"), coding.effectivePriority(at: now) == "HIGH" { return coding }
        return related.filter { $0 != left }.compactMap { book.guide($0) }.first
            ?? book.profile?.topics.first { $0.id != left }
    }

    var body: some View {
        GuideTime(rules: book.profile?.topics.compactMap(\.rule) ?? []) { now in
            if let a = book.guide(left), let b = secondary(at: now) {
                let recommendation = StudyDecision(a,b,now:now)
                VStack(spacing:0) {
                    HStack(spacing:8) {
                        choice(a, index:0)
                        Button {
                            left = b.id
                            right = a.id
                        } label: { Image(systemName:"arrow.left.arrow.right").frame(width:34,height:44) }
                        .accessibilityLabel("互换选项")
                        choice(b, index:1)
                    }.padding(.horizontal,16).padding(.bottom,9)
                    ScrollView {
                        VStack(alignment:.leading,spacing:13) {
                            Text(recommendation.heading).font(.title3.bold())
                            Text(recommendation.detail).font(.subheadline).foregroundStyle(.secondary)
                            Divider()
                            pair(a,b) { row in
                                VStack(alignment:.leading,spacing:6) {
                                    Text(row.priorityTitle(at: now)).font(.subheadline.bold())
                                    Text("\(pathwayYear(row.startYear))至\(pathwayYear(row.endYear))")
                                    if row.groupName == "证书" || row.rule != nil {
                                        Text(row.rule?.eligibilityTitle(at: now) ?? "本校资格待核实")
                                            .foregroundStyle(UniColor.secondary)
                                    }
                                    if let end = row.eligibleDeadline(now) {
                                        Text("截止 \(BulletinDraft.campusStamp(end))（北京时间）")
                                            .foregroundStyle(UniColor.secondary)
                                    }
                                }
                            }
                            comparison("先问自己",a,b) { book.choice($0.id)?.question ?? $0.value }
                            comparison("为什么考虑",a,b) { $0.stageReason(preview:false,now:now) }
                            comparison("怎么试一次",a,b) { book.choice($0.id)?.test ?? $0.steps.first ?? $0.value }
                            comparison("什么时候开始",a,b) { $0.timing }
                            comparison("如果先不做",a,b) { book.choice($0.id)?.fallback ?? $0.tradeoff }
                            Text("办理资格与日期以适用于你的当期原文为准。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.padding(18)
                    }
                    Divider()
                    HStack(spacing:12) {
                        reader(a,color:studyGreen)
                        reader(b,color:UniColor.violet)
                    }.padding(15)
                }
                .onAppear { if right.isEmpty { right = b.id } }
                .fullScreenCover(isPresented:Binding(get:{ side != nil }, set:{ if !$0 { side = nil } })) {
                    NavigationStack {
                        StudyChoicePicker(rows:book.profile?.topics ?? [], hide:side == 0 ? b.id : a.id) { id in
                            if side == 0 { left = id; right = b.id } else { right = id }
                            side = nil
                        }
                    }
                }
            } else {
                UniFeedback("缺少比较对象",systemImage:"scalemass")
            }
        }
        .navigationTitle("做比较").navigationBarTitleDisplayMode(.inline)
    }

    private func reader(_ row:PathwayTopic, color:Color) -> some View {
        UniNavigationLink { StudyReader(book:book,topic:row) } label: {
            Text(row.guideName + "指南").font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:46)
                .foregroundStyle(color).background(color.opacity(0.10), in:Capsule())
        }.buttonStyle(.plain)
    }

    private func choice(_ row:PathwayTopic, index:Int) -> some View {
        let color = index == 0 ? studyGreen : UniColor.violet
        return Button { side = index } label: {
            HStack {
                Text(row.guideName).font(.subheadline.bold())
                Spacer(minLength:2)
                Image(systemName:"chevron.down").font(.caption)
            }.frame(maxWidth:.infinity,minHeight:44).padding(.horizontal,10)
                .foregroundStyle(color).background(color.opacity(0.1), in:RoundedRectangle(cornerRadius:12))
        }
    }

    private func comparison(_ title:String, _ left:PathwayTopic, _ right:PathwayTopic,
                            value:@escaping (PathwayTopic) -> String) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Divider()
            Text(title).font(.headline)
            pair(left,right) { row in Text(value(row)).lineSpacing(4) }
        }
    }

    @ViewBuilder private func pair<Content:View>(_ a:PathwayTopic, _ b:PathwayTopic,
                                                @ViewBuilder content: @escaping (PathwayTopic) -> Content) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:12))
                                             : AnyLayout(HStackLayout(alignment:.top,spacing:16))
        layout {
            ForEach([a,b]) { row in
                VStack(alignment:.leading,spacing:6) {
                    if size.isAccessibilitySize { Text(row.guideName).bold() }
                    content(row)
                }
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
}

private struct StudyChoicePicker: View {
    let rows: [PathwayTopic]
    let hide: String
    let select: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        UniDirectory {
            ForEach(rows.filter { $0.id != hide && $0.matches(search) }) { row in
                Button(row.title) { select(row.id) }.foregroundStyle(.primary)
            }
        }
        .uniSearchBar(text: $search, prompt: "搜索指南")
        .navigationTitle("选择指南").navigationBarTitleDisplayMode(.inline)
        .toolbar { UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() } } }
    }
}
