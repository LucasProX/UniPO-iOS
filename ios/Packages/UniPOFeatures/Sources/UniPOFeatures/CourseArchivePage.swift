import SwiftUI
import UniPOCore
import UniPOUI

struct CourseArchivePage: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: ToolLibrary
    @State private var selected: CourseRestorePreview?
    @State private var clearing = false
    @State private var problem: String?
    let onRestore: () -> Void

    private var versions: [CourseRevision] { library.shelf.courseArchive?.entries ?? [] }

    var body: some View {
        NavigationStack {
            UniDirectory {
                if let current = library.shelf.timetable {
                    Section("正在使用") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(current.current.name).font(.title3.bold())
                            Text("\(current.terms.count) 个学期 · \(current.current.courses.count) 项当期课程")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                }
                Section {
                    if versions.isEmpty {
                        UniFeedback("还没有历史版本", systemImage: "clock.arrow.circlepath",
                            description: Text("添加、调课或导入后，可以在这里找回原课表。"))
                    } else {
                        ForEach(versions) { entry in
                            Button { prepare(entry) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "clock.arrow.circlepath").font(.title3)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(entry.reason).font(.headline).foregroundStyle(.primary)
                                        Text(entry.date, format: .dateTime.year().month().day().hour().minute().second())
                                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                        Text("\(entry.activeName) · 共 \(entry.termCount) 个学期，\(entry.courseCount) 项课程")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
                                }.padding(.vertical, 6)
                            }
                            .accessibilityHint("查看与当前课表的差异")
                        }
                    }
                } header: { Text("最近的修改") }
                  footer: { Text("仅在这台设备的当前身份下保留修改前的课表，最多五版。课表较大时保留的版本会减少。") }
            }
            .navigationTitle("历史版本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .cancellationAction) { UniBarButton(.close) { dismiss() } }
                if !versions.isEmpty {
                    UniTopItem(placement: .topBarTrailing) {
                        Button("清空", role: .destructive) { clearing = true }
                    }
                }
            }
            .uniConfirmationDialog("清空历史版本？当前课表和提醒不变，旧版本无法找回。", isPresented: $clearing, titleVisibility: .visible) {
                Button("清空所有历史版本", role: .destructive) {
                    if !library.update({ $0.courseArchive = nil }) {
                        problem = library.error ?? "未能清空，请重试"
                        library.error = nil
                    }
                }
            }
            .uniNavigationDestination(isPresented: Binding(
                get: { selected != nil }, set: { if !$0 { selected = nil } }
            )) {
                if let plan = selected {
                    CourseRestorePage(preview: plan) { restored in
                        selected = nil
                        if restored { onRestore() }
                    }
                }
            }
            .uniAlert("未能打开版本", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("知道了") {}
            } message: { Text(problem ?? "") }
        }.environment(\.timeZone, StudyClock.calendar.timeZone)
    }

    private func prepare(_ entry: CourseRevision) {
        guard let current = library.shelf.timetable, let history = library.shelf.courseArchive else {
            problem = "课表已更改，请重新进入"
            return
        }
        do { selected = try history.preview(id: entry.id, current: current) }
        catch { problem = "这份历史版本已不可用，当前课表没有改变。" }
    }
}

private struct CourseRestorePage: View {
    @EnvironmentObject private var library: ToolLibrary
    let preview: CourseRestorePreview
    let done: (Bool) -> Void
    @State private var restoring = false
    @State private var deleting = false
    @State private var issue: String?

    var body: some View {
        UniDirectory {
            Section {
                Text(preview.revision.reason).font(.title3.bold())
                Text(preview.revision.date, format: .dateTime.year().month().day().hour().minute().second())
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Text("恢复后使用「\(preview.target.current.name)」。所有学期一起恢复，课程提醒会同步更新，其他日程不变。")
                    .font(.subheadline)
                HStack {
                    ForEach(CourseDelta.Direction.allCases, id: \.rawValue) { kind in
                        VStack(spacing: 4) {
                            Text("\(preview.changes.filter { $0.direction == kind }.count)")
                                .font(.title2.bold()).foregroundStyle(kind.ink)
                            Text(kind.rawValue).font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                    }
                }
            }
            if preview.changes.isEmpty {
                Text("与当前课表一致").foregroundStyle(.secondary)
            } else {
                Section("变更明细") {
                    ForEach(preview.changes.indices, id: \.self) { i in
                        CourseDeltaRow(change: preview.changes[i])
                    }
                }
            }
        }
        .navigationTitle("恢复预览").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement: .topBarTrailing) {
                Button(role: .destructive) { deleting = true } label: {
                    Image(systemName: "trash").accessibilityLabel("删除这个版本")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !preview.changes.isEmpty {
                Button { restoring = true } label: {
                    Label("恢复这版课表", systemImage: "clock.arrow.circlepath")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(UniAction(primary:true)).buttonBorderShape(.capsule)
                .padding().background(UniColor.surface)
            }
        }
        .uniConfirmationDialog("恢复这版课表？当前课表会保留为历史版本。系统日历里的副本不受影响。",
                            isPresented: $restoring, titleVisibility: .visible) {
            Button("确认恢复") {
                do { try library.restoreTimetable(preview); done(true) }
                catch { issue = error.localizedDescription; library.error = nil }
            }
        }
        .uniConfirmationDialog("删除这个版本？当前课表不变，删除后无法找回。",
                            isPresented: $deleting, titleVisibility: .visible) {
            Button("删除这个版本", role: .destructive) {
                if library.update({ $0.courseArchive?.remove(id: preview.id) }) { done(false) }
                else { issue = library.error ?? "删除失败，请重试"; library.error = nil }
            }
        }
        .uniAlert("未能保存", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("重新核对") { done(false) }
        } message: { Text(issue ?? "") }
    }
}

private struct CourseDeltaRow: View {
    let change: CourseDelta

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(change.direction.rawValue).font(.footnote.bold()).foregroundStyle(change.direction.ink)
                Text(change.title).font(.headline)
            }
            if !change.addedWeeks.isEmpty {
                Text("补回 " + change.addedWeeks).font(.subheadline.bold()).foregroundStyle(CourseDelta.Direction.add.ink)
            }
            if !change.removedWeeks.isEmpty {
                Text("移除 " + change.removedWeeks).font(.subheadline.bold()).foregroundStyle(CourseDelta.Direction.remove.ink)
            }
            if !change.before.isEmpty { Text("当前  " + change.before).font(.subheadline).foregroundStyle(.secondary) }
            if !change.after.isEmpty { Text("恢复后  " + change.after).font(.subheadline.weight(.medium)) }
        }.padding(.vertical, 5)
    }
}

private extension CourseDelta.Direction {
    var ink: Color {
        switch self {
        case .add: return UniColor.jade
        case .update: return UniColor.blue
        case .remove: return UniColor.danger
        }
    }
}
