import SwiftUI
import UniPOCore
import UniPOUI

struct CoursePreview: View {
    let term: CampusTerm
    let candidate: TransferCandidate
    let commit: (CampusTerm) throws -> Void
    @State private var lines: [CourseImportLine]
    @State private var editing: CourseImportLine?
    @State private var separate = false
    @State private var problems = false
    @State private var issue: String?
    @State private var original: ToolPhoto?
    @State private var working = false
    @State private var newID = UUID().uuidString

    init(term:CampusTerm,candidate:TransferCandidate,commit:@escaping (CampusTerm) throws -> Void) {
        self.term = term
        self.candidate = candidate
        self.commit = commit
        if case .lines(let rows,_) = candidate.payload { _lines = State(initialValue:rows) }
        else { _lines = State(initialValue:[]) }
    }

    private var base: CampusTerm {
        if !separate { return term }
        var fresh = term
        fresh.id = newID
        fresh.name = String(term.name.prefix(32)) + " · 导入"
        fresh.courses = []
        return fresh
    }

    private var screenshot: ToolPhoto? {
        if case .lines(_,let photo) = candidate.payload { return photo }
        return nil
    }

    var body: some View {
        Group {
            switch candidate.payload {
            case .term(let incoming): summary(incoming)
            case .lines(_,let photo): corrections(photo:photo)
            case .pages: Text("请先选择工作表")
            }
        }
        .navigationTitle("校对课表").navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item:$editing) { row in
            CorrectionForm(row:row, term:base, photo:screenshot) { updated in
                if let index = lines.firstIndex(where:{ $0.id == updated.id }) { lines[index] = updated }
                else { lines.append(updated) }
            }
        }
        .fullScreenCover(item:$original) { source in OriginalSchedule(photo:source) }
        .uniAlert("未能导入",isPresented:Binding(get:{ issue != nil },set:{ if !$0 { issue = nil } })) {
            Button("知道了") {}
        } message: { Text(issue ?? "") }
    }

    private func summary(_ incoming: CampusTerm) -> some View {
        UniEditor {
            Section {
                Text(incoming.name).font(.headline)
                Text("\(incoming.start) 起，\(incoming.length) 周  ·  \(incoming.courses.count) 门课")
            } footer: {
                Text("保存为新学期，保留其他学期。接收的课程不会自动启用本机提醒。")
            }
            ForEach(incoming.courses) { course in
                VStack(alignment:.leading,spacing:6) {
                    Text(course.name).font(.headline)
                    Text("周\(CampusTerm.weekdays[course.day-1])  ·  \(course.first)–\(course.last) 节  ·  \(course.weekLabel)")
                    Text([course.place,course.teacher,course.notes].filter { !$0.isEmpty }.joined(separator:"  "))
                        .foregroundStyle(.secondary)
                }.font(.subheadline)
            }
        }.safeAreaInset(edge:.bottom) { save("保存为新学期",incoming,valid:true) }
    }

    private func corrections(photo:ToolPhoto?) -> some View {
        let batch = CourseBatch(lines:lines,term:base)
        return UniEditor {
            Section {
                Toggle("以当前作息新建学期",isOn:$separate)
                Text("\(batch.added) 门待导入  ·  \(batch.errors) 条需校对  ·  \(batch.checks.filter { $0.duplicate }.count) 条重复")
                    .font(.subheadline.bold())
                Toggle("只看需校对的行",isOn:$problems)
                if let photo {
                    Button { original = photo } label: {
                        HStack {
                            Image(uiImage:photo.thumb).resizable().scaledToFit().frame(width:80,height:74)
                            Text("对照截图原文")
                        }
                    }
                }
            } footer: {
                Text("点一行修改，取消勾选可跳过。重复项不会再次添加。请核对周次、星期、教室和节次，尤其是识别的结果。")
            }

            ForEach(batch.checks.filter { !problems || ($0.error != nil && $0.line.include) }) { check in
                HStack(spacing:13) {
                    Button {
                        if let n = lines.firstIndex(where:{ $0.id == check.id }) { lines[n].include.toggle() }
                    } label: {
                        Image(systemName:check.line.include ? "checkmark.circle.fill" : "circle")
                            .frame(width:44,height:50).contentShape(Rectangle())
                    }.buttonStyle(.borderless).accessibilityLabel(check.line.include ? "跳过这一行" : "包含这一行")
                    Button { editing = check.line } label: {
                        VStack(alignment:.leading,spacing:6) {
                            Text(check.line.label).font(.caption).foregroundStyle(.secondary)
                            Text(check.line.name.isEmpty ? "课程名待补全" : check.line.name).font(.headline)
                            Text([check.line.day,check.line.periods,check.line.weeks,check.line.place]
                                .filter { !$0.isEmpty }.joined(separator:"  ·  "))
                                .font(.subheadline).foregroundStyle(.secondary)
                            if !check.line.include { Text("已跳过").foregroundStyle(.secondary) }
                            else if let error = check.error { Text(error).foregroundStyle(UniColor.danger) }
                            else if check.duplicate { Text("已存在，不重复添加").foregroundStyle(.secondary) }
                        }
                        .multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.padding(.vertical,3)
            }
            Button("补充遗漏的课程") {
                editing = CourseImportLine(label:"手工补充",name:"",day:"",periods:"",weeks:"")
            }.disabled(lines.count >= 400)
        }
        .safeAreaInset(edge:.bottom) {
            save("导入 \(batch.added) 门课",batch.result, valid:batch.canSave)
        }
    }

    private func save(_ text:String,_ term:CampusTerm,valid:Bool) -> some View {
        Button {
            guard !working else { return }
            working = true
            do { try term.validate();try commit(term) }
            catch { issue = error.localizedDescription;working = false }
        } label: {
            Text(text).frame(maxWidth:.infinity)
        }
        .disabled(!valid || working).buttonStyle(UniAction(primary:true)).controlSize(.large)
        .padding(.horizontal,16).padding(.vertical,10).background(UniColor.surface)
    }
}

private struct CorrectionForm: View {
    let initial:CourseImportLine
    @State private var row:CourseImportLine
    let term:CampusTerm
    let photo:ToolPhoto?
    let commit:(CourseImportLine)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var original: ToolPhoto?
    @State private var discard = false

    init(row:CourseImportLine,term:CampusTerm,photo:ToolPhoto?,commit:@escaping (CourseImportLine)->Void) {
        initial = row
        _row = State(initialValue: row)
        self.term = term
        self.photo = photo
        self.commit = commit
    }

    private var issue: String? {
        do { _ = try row.resolve(in:term,color:0);return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                if !row.raw.isEmpty || photo != nil {
                    Section("原文") {
                        if !row.raw.isEmpty { Text(row.raw).textSelection(.enabled) }
                        if let photo {
                            Button("查看截图") { original = photo }
                        }
                    }
                }
                Section {
                    TextField("课程名称",text:$row.name,axis:.vertical).lineLimit(1...4)
                    TextField("星期，如 周三",text:$row.day)
                    TextField("节次，如 1-2",text:$row.periods)
                    TextField("周次，如 1-15单 或 2、6、8",text:$row.weeks)
                    TextField("教室",text:$row.place,axis:.vertical).lineLimit(1...3)
                    TextField("教师",text:$row.teacher)
                    TextField("备注",text:$row.notes,axis:.vertical)
                    Toggle("导入这一行",isOn:$row.include)
                }
                if row.include, let issue { Text(issue).foregroundStyle(UniColor.danger) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(row.label).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) {
                    Button("取消") {
                        if row == initial { dismiss() } else { discard = true }
                    }
                }
                UniTopItem(placement:.confirmationAction) {
                    Button("保存") { commit(row); dismiss() }.disabled(row.include && issue != nil)
                }
            }
            .uniConfirmationDialog("放弃这行的校对修改？",isPresented:$discard,titleVisibility:.visible) {
                Button("放弃修改",role:.destructive) { dismiss() }
                Button("继续校对",role:.cancel) {}
            }
            .fullScreenCover(item:$original) { source in OriginalSchedule(photo:source) }
        }
    }
}

private struct OriginalSchedule: View {
    let photo: ToolPhoto
    @State private var resolved: UIImage?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    private func clamped(_ value:CGFloat) -> CGFloat { min(5,max(1,value)) }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let image = resolved ?? photo.thumb
                let zoom = clamped(scale * magnification)
                let fit = min(proxy.size.width,proxy.size.height * image.size.width / max(1,image.size.height))
                ScrollView([.vertical,.horizontal]) {
                    Image(uiImage:image).resizable().scaledToFit()
                        .frame(width:max(1,fit * zoom))
                        .frame(minWidth:proxy.size.width,minHeight:proxy.size.height)
                        .contentShape(Rectangle())
                        .accessibilityLabel("原课表截图")
                        .onTapGesture(count:2) { scale = scale > 1 ? 1 : 2.5 }
                }
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($magnification) { value, state, _ in state = value.magnification }
                        .onEnded { scale = clamped(scale * $0.magnification) }
                )
            }
            .background(UniColor.paper)
            .overlay(alignment:.top) {
                if failed {
                    Text("原图暂时无法读取，当前显示缩略图。")
                        .font(.footnote).padding(10).background(UniColor.surface)
                }
            }
            .task(id:photo.id) {
                guard resolved == nil else { return }
                let source = photo
                let raster = try? await Task.detached { try source.image(limit:3200) }.value
                guard !Task.isCancelled else { return }
                resolved = raster
                failed = raster == nil
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                HStack(spacing:8) {
                    Button { scale = clamped(scale - 0.5) } label: {
                        Image(systemName:"minus.magnifyingglass").frame(width:44,height:44)
                    }.disabled(scale <= 1).accessibilityLabel("缩小")
                    UniRangeControl(value:$scale,in:1...5)
                        .accessibilityLabel("原图缩放")
                        .accessibilityValue("\(Int(scale * 100))%")
                    Button { scale = clamped(scale + 0.5) } label: {
                        Image(systemName:"plus.magnifyingglass").frame(width:44,height:44)
                    }.disabled(scale >= 5).accessibilityLabel("放大")
                }.padding(.horizontal,16).padding(.vertical,8).background(UniColor.surface)
            }
            .navigationTitle("原课表").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { UniBarButton(.close) { dismiss() } }
                UniTopItem(placement:.primaryAction) { Button("整图") { scale = 1 }.disabled(scale <= 1) }
            }
        }
    }
}
