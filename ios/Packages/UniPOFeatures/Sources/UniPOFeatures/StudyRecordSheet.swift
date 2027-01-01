import SwiftUI
import UniPOCore
import UniPOUI

struct StudyRecordSheet: View {
    let book: StudyBook
    let ref: StudyEditorRef
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date
    @State private var row: StudyRecord?
    @State private var text = ""
    @State private var minutes = 30
    @State private var warning: String?
    @State private var removing = false
    @State private var discarding = false
    @State private var version = UUID()

    init(book:StudyBook,ref:StudyEditorRef) {
        self.book = book
        self.ref = ref
        _day = State(initialValue:StudyClock.date(ref.day) ?? Date())
    }

    private var changed: Bool {
        guard let row else { return false }
        return text != row.note || minutes != (row.minutes == 0 ? 30 : row.minutes)
    }
    private var bounds: ClosedRange<Date> {
        let end = StudyClock.date(book.workspace?.today ?? "") ?? Date()
        let first = StudyClock.calendar.date(byAdding:.year,value:-5,to:end) ?? end
        return first...end
    }
    private var acceptable: Bool {
        row?.day == StudyClock.day(day) && !book.saving && !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            && text.utf16.count <= 600 && (1...720).contains(minutes)
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text(book.library?.step(ref.step)?.title ?? "成长练习").font(.headline)
                    UniDateField("练习日期",selection:$day,in:bounds,displayedComponents:.date)
                        .disabled(changed || book.saving)
                } footer: {
                    Text(changed ? "先保存这次修改，再切换日期。" : "每项练习每日记录一次，已有内容可以修改。")
                }
                if let row, row.day == StudyClock.day(day) {
                    Section {
                        UniCounter("本次投入", unit: "分钟",value:$minutes,in:1...720)
                        ScrollView(.horizontal,showsIndicators:false) {
                            HStack {
                                ForEach([15,30,45,60,90,120,180],id:\.self) { value in
                                    Button("\(value)") { minutes = value }.buttonStyle(UniAction())
                                }
                            }
                        }
                        TextField("今天做了什么，下一步想解决什么？",text:$text,axis:.vertical)
                            .lineLimit(5...15)
                    } footer: { Text("\(text.utf16.count) / 600    只有你能看到这条记录") }
                    if row.minutes > 0 {
                        Section { Button("删除这天的记录",role:.destructive) { removing = true } }
                    }
                    if let issue = book.editIssue {
                        Section {
                            Text(issue).foregroundStyle(UniColor.danger)
                            if !text.isEmpty {
                                Text("保留了你刚写的内容，复制后再关闭或刷新。").font(.footnote)
                                Text(text).textSelection(.enabled)
                            }
                        }
                    }
                } else if let warning {
                    Button(warning + " 重试") { Task { await read() } }
                } else { UniBusy() }
            }
            .navigationTitle("记一次练习").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) {
                    Button("取消") { if changed { discarding = true } else { dismiss() } }
                        .disabled(book.saving)
                }
                UniTopItem(placement:.confirmationAction) {
                    Button("保存") { submit(delete:false) }.disabled(!acceptable)
                }
            }
            .uniConfirmationDialog("删除后这次投入和文字会一并清除",isPresented:$removing,titleVisibility:.visible) {
                Button("删除记录",role:.destructive) { submit(delete:true) }
            }
            .uniConfirmationDialog("放弃这次修改？",isPresented:$discarding,titleVisibility:.visible) {
                Button("放弃",role:.destructive) { dismiss() }
            }
        }
        .task(id:StudyClock.day(day)) { await read() }
        .interactiveDismissDisabled(changed || book.saving)
        .environment(\.timeZone,StudyClock.calendar.timeZone).tint(studyGreen)
    }

    private func read() async {
        let target = StudyClock.day(day)
        let id = UUID()
        let scope = auth.authenticationRevision
        version = id
        row = nil
        warning = nil
        book.editIssue = nil
        do {
            let result = try await APIClient.shared.studyRecord(ref.step,day:target)
            guard !Task.isCancelled, id == version, result.day == target, target == StudyClock.day(day),
                  scope == auth.authenticationRevision else { return }
            minutes = result.minutes > 0 ? result.minutes : 30
            text = result.note
            row = result
        } catch {
            if !Task.isCancelled && id == version && scope == auth.authenticationRevision {
                warning = error.localizedDescription
            }
        }
    }

    private func submit(delete:Bool) {
        guard let row, row.day == StudyClock.day(day) else { return }
        Task {
            if await book.save(auth,action:{
                if delete { _ = try await APIClient.shared.removeStudyRecord(row) }
                else { _ = try await APIClient.shared.updateStudyRecord(row,minutes:minutes,note:text) }
            }) { dismiss() }
        }
    }
}
