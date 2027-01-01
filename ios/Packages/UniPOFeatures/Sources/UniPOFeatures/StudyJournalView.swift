import SwiftUI
import UniPOCore
import UniPOUI

struct StudyEditorRef: Identifiable {
    let step: String
    let day: String
    var id: String { step + ":" + day }
}

struct StudyJournalView: View {
    let book: StudyBook
    let step: String?
    @Environment(AuthStore.self) private var auth
    @State private var active = 0
    @State private var records = [StudyRecord]()
    @State private var cursor: String?
    @State private var running = false
    @State private var message: String?
    @State private var editing: StudyEditorRef?
    @State private var loadingID = UUID()

    var body: some View {
        Group {
            if let work = book.workspace {
                UniDirectory(.management) {
                    Section {
                        if let step {
                            Text(book.library?.step(step)?.title ?? "练习记录").font(.headline)
                            if let total = work.totals.first(where: { $0.id == step }) {
                                Text("累计 \(total.days) 天   \(total.minutes) 分钟").foregroundStyle(studyGreen)
                            }
                        } else {
                            StudyWeekView(work:work)
                            StudyHeatmap(work:work)
                        }
                        UniChoiceBar("内容",selection:$active, [(0,"每天记录"),(1,"已完成的成果")])
                    }
                    if active == 1 { outcomes(work) } else { daily }
                }
                .refreshable {
                    await book.load(auth,reload:true)
                    if book.issue != nil { await fetch(reset:true) }
                }
                .task(id:book.revision) { await fetch(reset:true) }
                .toolbar {
                    UniTopItem(placement:.topBarTrailing) {
                        if let step {
                            Button { editing = StudyEditorRef(step:step,day:work.today) } label: {
                                Image(systemName:"square.and.pencil").accessibilityLabel("记一次练习")
                            }
                        } else {
                            UniMenu {
                                ForEach(book.tracks()) { track in
                                    UniMenuBranch(track.name) {
                                        ForEach(track.steps) { item in
                                            UniMenuOption(item.title) { editing = StudyEditorRef(step:item.id,day:work.today) }
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName:"square.and.pencil").accessibilityLabel("选择练习并记录")
                            }
                        }
                    }
                }
            } else {
                VStack(spacing:18) {
                    Image(systemName:"book.closed").font(.largeTitle).foregroundStyle(studyGreen)
                    Text("保存自己的练习、每周投入和作品").font(.headline)
                    StudyLoginAction(book:book)
                }.padding(20)
            }
        }
        .navigationTitle("练习记录").navigationBarTitleDisplayMode(.inline).tint(studyGreen)
        .fullScreenCover(item:$editing) { ref in StudyRecordSheet(book:book,ref:ref) }
    }

    private var daily: some View {
        Section {
            ForEach(records) { row in
                Button { editing = StudyEditorRef(step:row.step,day:row.day) } label: {
                    StudyLogLine(book:book,row:row,showTitle:step == nil)
                }.buttonStyle(.plain)
            }
            if running { UniBusy() }
            else if let message {
                Button(message + "  点击重试") { Task { await fetch(reset:records.isEmpty) } }
            } else if records.isEmpty {
                Text("还没有练习记录。点右上角写下今天的第一步。").foregroundStyle(.secondary)
            } else if cursor != nil {
                Button("更早的记录") { Task { await fetch(reset:false) } }
            }
        }
    }

    private func outcomes(_ work:StudyWorkspace) -> some View {
        let done = work.completed.filter { step == nil || $0.id == step }
        return Section {
            if done.isEmpty { Text("完成练习时可把作品存到这里。").foregroundStyle(.secondary) }
            ForEach(done) { row in
                UniNavigationLink {
                    StudyPracticeView(book:book,key:row.id)
                } label: {
                    VStack(alignment:.leading,spacing:7) {
                        if let date = row.completedAt {
                            Text(ActivityTime.short(date)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(book.library?.step(row.id)?.title ?? "成长练习").font(.headline)
                        if let text = row.outcome { Text(text).font(.subheadline).lineLimit(5) }
                    }.padding(.vertical,5)
                }
            }
        }
    }

    private func fetch(reset: Bool) async {
        guard reset || (!running && cursor != nil) else { return }
        let id = UUID()
        let scope = auth.authenticationRevision
        loadingID = id
        if reset { records = []; cursor = nil }
        running = true
        message = nil
        defer { if id == loadingID { running = false } }
        do {
            let page = try await APIClient.shared.studyRecords(step:step,cursor:cursor)
            guard !Task.isCancelled, id == loadingID, scope == auth.authenticationRevision else { return }
            let seen = Set(records.map(\.id))
            records.append(contentsOf:page.items.filter { !seen.contains($0.id) })
            cursor = page.nextCursor
        } catch {
            if !Task.isCancelled && id == loadingID && scope == auth.authenticationRevision {
                message = error.localizedDescription
            }
        }
    }
}

struct StudyLogLine: View {
    let book: StudyBook
    let row: StudyRecord
    let showTitle: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(row.day).foregroundStyle(.secondary)
                Text("\(row.minutes) 分钟").bold().foregroundStyle(studyGreen)
                Spacer()
                Image(systemName:"pencil").foregroundStyle(.secondary)
            }.font(.footnote)
            if showTitle { Text(book.library?.step(row.step)?.title ?? "成长练习").font(.headline) }
            Text(row.note).font(.subheadline).lineLimit(4).foregroundStyle(.secondary)
        }.padding(.vertical,4).multilineTextAlignment(.leading).contentShape(Rectangle())
    }
}

private struct StudyHeatmap: View {
    let work: StudyWorkspace
    var body: some View {
        let now = StudyClock.date(work.today) ?? Date()
        let start = now.addingTimeInterval(-Double(77 + StudyClock.weekday(now)) * 86400)
        let values = Dictionary(work.days.map { ($0.day,$0.minutes) },uniquingKeysWith:max)
        VStack(alignment:.leading,spacing:9) {
            Text("最近 12 周").font(.footnote).foregroundStyle(.secondary)
            HStack(spacing:4) {
                ForEach(0..<12,id:\.self) { col in
                    VStack(spacing:4) {
                        ForEach(0..<7,id:\.self) { row in
                            let day = start.addingTimeInterval(Double(col * 7 + row) * 86400)
                            let key = StudyClock.day(day)
                            let value = values[key] ?? 0
                            RoundedRectangle(cornerRadius:3)
                                .fill(day > now ? Color.clear : value > 0 ? studyGreen.opacity(min(1,0.27 + Double(value)/140)) : Color(uiColor:.secondarySystemFill))
                                .frame(height:12)
                                .accessibilityLabel("\(key)  \(value) 分钟")
                                .accessibilityHidden(day > now)
                        }
                    }
                }
            }
            Text("每列一周，颜色越深投入越多。").font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical,6)
    }
}
