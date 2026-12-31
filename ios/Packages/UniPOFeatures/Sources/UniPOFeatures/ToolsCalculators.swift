import SwiftUI
import UniPOCore
import UniPOUI

struct ToolGradeView: View {
    struct Course: Identifiable, Equatable {
        let id = UUID()
        var title = ""
        var credit = ""
        var grade = ""
    }
    let targeting: Bool
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var rules = false
    @State private var courses = [Course()]

    // In-memory examples are opt-in. An edited row must survive "移除示例".
    private static let samples = [
        Course(title: "高等数学", credit: "4", grade: "88"),
        Course(title: "大学英语", credit: "3", grade: "92"),
        Course(title: "数据结构", credit: "3", grade: "80")
    ]
    private var empty: Bool {
        courses.count <= 1 && courses.allSatisfy { $0.title.isEmpty && $0.credit.isEmpty && $0.grade.isEmpty }
    }
    private var hasSamples: Bool { courses.contains { Self.samples.contains($0) } }
    @State private var scale = ToolScale.bands
    @State private var desired = ""
    @State private var remaining = ""
    @State private var maxPoints = 4
    @State private var examMode = true
    @State private var coursework = ""
    @State private var examWeight = ""
    @State private var goal = ""

    var body: some View {
        UniEditor {
            if targeting {
                UniChoiceBar("计算目标", selection: $examMode, [(true,"期末成绩"),(false,"累计绩点")])
            } else {
                summary
            }
            if targeting && examMode {
                Section("百分制 · 期末占比用百分数填写") {
                    TextField("当前平时分", text: $coursework)
                        .accessibilityIdentifier("exam.coursework")
                    TextField("期末考试占比，例如 60", text: $examWeight)
                        .accessibilityIdentifier("exam.weight")
                    TextField("目标总评", text: $goal)
                        .accessibilityIdentifier("exam.goal")
                }
                .keyboardType(.decimalPad)
            } else {
                courseEditor
            }
            if targeting {
                Section("估算结果") {
                    switch estimate {
                    case .success(let text):
                        Text(text).uniFont(17, weight: .semibold).foregroundStyle(UniColor.ink)
                        ShareLink(item: text) { Label("分享结果", systemImage: "square.and.arrow.up") }
                    case .failure(let error): Text(error.localizedDescription).foregroundStyle(UniColor.inkSoft)
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    private var maximum: Double { scale == .gradePoint ? Double(maxPoints) : 4 }

    private func totals() throws -> ToolGrades {
        try ToolGrades(rows: courses.map { row in
            guard let points = Double(row.grade), let credit = Double(row.credit),
                  scale != .gradePoint || points <= maximum else { throw ToolIssue("请输入每门课的学分和有效成绩") }
            return (credit, points)
        }, scale: scale)
    }

    private func description(_ grades: ToolGrades) -> String {
        var text = String(format: "已修 %g 学分 · 平均绩点 %.3f", grades.credits, grades.gpa)
        if scale != .gradePoint { text += String(format: "\n加权平均分 %.2f", grades.weightedMean) }
        return text
    }

    private var summary: some View {
        let result = Result { try totals() }
        let layout = type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 11) {
            layout {
                HStack(spacing: 9) {
                    ToolArtwork(kind: .grades, size: 33)
                    Text(hasSamples ? "示例成绩" : "成绩概览")
                        .font(.headline).foregroundStyle(UniColor.ink).accessibilityAddTraits(.isHeader)
                }
                if type < .xxLarge { Spacer(minLength: 0) }
                if empty && scale != .gradePoint {
                    Button {
                        guard empty, scale != .gradePoint else { return }
                        withAnimation(reduced ? nil : UniMotion.change) { courses = Self.samples }
                    } label: {
                        Label("试算示例", systemImage: "play.circle").frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("grades.example")
                } else if hasSamples {
                    Button("移除示例") {
                        withAnimation(reduced ? nil : UniMotion.change) {
                            courses.removeAll { Self.samples.contains($0) }
                            if courses.isEmpty { courses = [Course()] }
                        }
                    }
                    .frame(minHeight: 44).accessibilityHint("只移除未改动的示例课程")
                }
                if case .success(let grades) = result {
                    ShareLink(item: (hasSamples ? "示例成绩\n" : "") + description(grades)) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("分享结果")
                }
            }
            .buttonStyle(TactileButton()).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
            switch result {
            case .success(let grades): metrics(grades)
            case .failure(let issue):
                Text(empty ? "填入每门课的学分和成绩，即可查看加权结果。" : issue.localizedDescription)
                    .font(.subheadline).foregroundStyle(UniColor.secondary).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 5).listRowSeparator(.hidden)
    }

    private func metrics(_ grades: ToolGrades) -> some View {
        let stacked = type >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 11))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 10))
        return layout {
            figure("平均绩点", value: String(format: "%.3f", grades.gpa), main: true)
            if !stacked { Spacer(minLength: 0) }
            if scale != .gradePoint {
                figure("加权平均分", value: String(format: "%.2f", grades.weightedMean))
                if !stacked { Spacer(minLength: 0) }
            }
            figure("已修学分", value: String(format: "%g", grades.credits))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description(grades))
        .accessibilityIdentifier("grades.summary")
    }

    private func figure(_ title: String, value: String, main: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value).uniFont(main ? 32 : 21, weight: .semibold).monospacedDigit()
                .foregroundStyle(main ? UniColor.link : UniColor.ink).lineLimit(1).minimumScaleFactor(0.65)
                .contentTransition(reduced ? .identity : .numericText())
                .animation(reduced ? nil : UniMotion.feedback, value: value)
            Text(title).font(.caption).foregroundStyle(UniColor.secondary)
        }
    }

    @ViewBuilder private var courseEditor: some View {
        Section {
            UniSelectionField("换算方式", selection: $scale, values: ToolScale.allCases, inline: true) { $0.rawValue }
            if scale == .gradePoint {
                UniSelectionField("满绩点", selection: $maxPoints, [(4, "4.0"), (5, "5.0")], inline: true)
            }
        } footer: {
            if targeting {
                conversionRule
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        withAnimation(reduced ? nil : UniMotion.change) { rules.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Text("换算规则，以学校规定为准")
                            Image(systemName: rules ? "chevron.up" : "chevron.down").font(.caption2)
                        }
                        .foregroundStyle(UniColor.link).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(TactileButton()).accessibilityValue(rules ? "已展开" : "已收起")
                    if rules { conversionRule.lineSpacing(4).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
        Section("已修课程") {
            ForEach($courses) { $course in
                courseEntry($course)
            }
            .onDelete { courses.remove(atOffsets: $0) }
            Button { courses.append(Course()) } label: {
                Label("添加课程", systemImage: "plus")
                    .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(TactileButton())
        }
        if targeting {
            Section("还需要多少绩点") {
                TextField("目标累计绩点", text: $desired).keyboardType(.decimalPad)
                TextField("剩余学分", text: $remaining).keyboardType(.decimalPad)
            }
        }
    }

    @ViewBuilder private var conversionRule: some View {
        switch scale {
        case .bands: Text("按最低分换算绩点。90→4，85→3.7，82→3.3，78→3，75→2.7，72→2.3，68→2，64→1.5，60→1，未及格计 0。")
        case .linear: Text("及格课程按（分数 − 50）÷ 10，最高 4.0，低于 60 计 0。")
        case .gradePoint: Text("以学校规则为准。已有累计绩点时，可用一行输入已修总学分与当前绩点。")
        }
    }

    private func courseEntry(_ course: Binding<Course>) -> some View {
        let layout = type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("课程名（选填）", text: course.title)
                    .font(.body.weight(.medium)).frame(minHeight: 38)
                if Self.samples.contains(course.wrappedValue) {
                    Text("示例").font(.caption).foregroundStyle(UniColor.tertiary)
                }
            }
            layout {
                scoreField("学分", value: course.credit)
                scoreField(scale == .gradePoint ? "绩点" : "百分成绩", value: course.grade)
            }
        }
    }

    private func scoreField(_ label: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.footnote).foregroundStyle(UniColor.secondary)
            TextField("填写", text: value).keyboardType(.decimalPad)
                .font(.body).monospacedDigit().multilineTextAlignment(.trailing).accessibilityLabel(label)
        }
        .padding(.horizontal, 11).frame(minHeight: 44)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var estimate: Result<String, Error> {
        Result {
            if targeting && examMode {
                guard let base = Double(coursework), let weight = Double(examWeight), let score = Double(goal) else {
                    throw ToolIssue("请输入平时分、期末占比和目标总评")
                }
                let needed = try ToolGrades.examScore(coursework: base, examWeight: weight, goal: score)
                let result = needed > 100.0000001 ? "所需分数超过满分，请调整目标" :
                    String(format: "按整数计分，期末至少需要 %.0f 分", max(0, ceil(needed - 0.0000001)))
                return result + "\n总评 = 平时分 × 平时占比 + 期末分 × 期末占比。未计入单科及格要求。"
            }
            let top = maximum
            let grades = try totals()
            var text = description(grades)
            if targeting {
                guard let goal = Double(desired), let left = Double(remaining), goal <= top else {
                    throw ToolIssue("请填写有效的目标绩点和剩余学分")
                }
                let needed = try grades.required(target: goal, remaining: left)
                text += String(format: "\n剩余课程需要的平均绩点 %.3f", needed)
                if needed > top + 0.0000001 { text += "\n已超过满绩点，建议调整目标" }
            }
            return text
        }
    }
}

struct ToolHouseView: View {
    let kind: ToolKind
    @State private var input = ""
    @State private var count = 1
    @State private var days = 7
    @State private var start = Date()
    @State private var result = ""
    @State private var error: String?

    var body: some View {
        UniEditor {
            Section {
                TextField(kind == .bills ? "例如 小陈 35.50\n小王 0\n小李 21" : "每行一个名字", text: $input, axis: .vertical)
                    .lineLimit(5...14)
            } header: { Text(kind == .bills ? "每行填写姓名和垫付金额，空格分隔" : "参与名单") }
            footer: {
                if kind == .bills { Text("没垫付的同学填 0。均分到分，多出的几分从名单第一人依次承担。") }
                else { Text("支持换行、逗号和顿号，重名请加编号。") }
            }

            if kind != .bills {
                Section {
                    UniCounter(kind == .draw ? "抽取 \(count) 人" : "每天 \(count) 人", value: $count, in: 1...200)
                    if kind == .rota {
                        UniDateField("开始日期", selection: $start, displayedComponents: .date)
                        UniCounter("连续 \(days) 天", value: $days, in: 1...90)
                    }
                }
            }
            Button(kind == .draw ? "随机抽取，不重复" : kind == .rota ? "生成轮值表" : "计算转账方案") {
                do { result = try calculate(); error = nil }
                catch { self.error = error.localizedDescription; result = "" }
            }
            if let error { Text(error).foregroundStyle(UniColor.danger) }
            if !result.isEmpty {
                Section("结果") {
                    Text(result).uniFont(16, weight: .medium).lineSpacing(6).textSelection(.enabled)
                    ShareLink(item: result) { Label("分享", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: input) { _, _ in clear() }
        .onChange(of: count) { _, _ in clear() }
        .onChange(of: days) { _, _ in clear() }
        .onChange(of: start) { _, _ in clear() }
    }

    private func clear() { result = ""; error = nil }

    private func calculate() throws -> String {
        if kind == .bills {
            var names = [String](), paid = [Int]()
            for row in input.split(whereSeparator: \.isNewline) {
                let parts = row.split(whereSeparator: \.isWhitespace)
                guard !parts.isEmpty else { continue }
                guard parts.count > 1, let last = parts.last else { throw ToolIssue("请在姓名后用空格分隔金额") }
                names.append(parts.dropLast().joined(separator: " "))
                paid.append(try ToolHousehold.cents(String(last)))
            }
            let transfers = try ToolHousehold.settle(names: names, paid: paid)
            let total = paid.reduce(0, +)
            var lines = [String(format: "共 %.2f 元 · %d 人", Double(total) / 100, names.count)]
            if transfers.isEmpty { lines.append("已经均摊，无需转账") }
            for transfer in transfers {
                lines.append("\(transfer.from) → \(transfer.to) " + String(format: "%.2f 元", Double(transfer.cents) / 100))
            }
            return lines.joined(separator: "\n")
        }
        let names = try ToolHousehold.members(input)
        guard count <= names.count else { throw ToolIssue("人数不能超过名单人数") }
        if kind == .draw { return "抽签结果\n" + names.shuffled().prefix(count).joined(separator: "、") }
        let rows = try (0..<days).map { day -> String in
            guard let date = Calendar.current.date(byAdding: .day, value: day, to: start) else { throw ToolIssue("日期无效") }
            let people = try ToolHousehold.rotation(names: names, day: day, count: count)
            return date.formatted(.dateTime.month().day().weekday()) + "  " + people.joined(separator: "、")
        }
        return "值日安排\n" + rows.joined(separator: "\n")
    }
}
