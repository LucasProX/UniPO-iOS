import SwiftUI
import UniPOCore
import UniPOUI

import UniformTypeIdentifiers
import PhotosUI

struct CourseTransfer: View {
    let term: CampusTerm
    let week: Int
    let commit: (CampusTerm) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var work = ToolWork()
    @State private var details = false
    @State private var alarms = false
    @State private var choosing = false
    @State private var paste = ""
    @State private var pasting = false
    @State private var review: TransferCandidate?
    @State private var scannedReview: TransferCandidate?
    @State private var sheets = [CourseSheetInput]()
    @State private var sheetMenu = false
    @State private var photo: PhotosPickerItem?
    @State private var scan: ToolPhoto?

    private var types: [UTType] {
        ["json","csv","xlsx","tsv","txt","ics"].compactMap { UTType(filenameExtension:$0) } + [.plainText]
    }

    var body: some View {
        NavigationStack {
            UniEditor {
                Section {
                    Text(term.name).font(.headline)
                    Text("\(term.start) 起  ·  \(term.length) 周  ·  \(term.courses.count) 门课").foregroundStyle(.secondary)
                }
                Section {
                    Button { choosing = true } label: {
                        Label("从课表文件导入",systemImage:"doc.badge.plus")
                    }
                    PhotosPicker(selection:$photo,matching:.images) {
                        Label("从课表截图识别",systemImage:"viewfinder")
                    }
                    DisclosureGroup("粘贴课程明细",isExpanded:$pasting) {
                        TextField("课程、星期、节次、周次、教室、教师、备注",text:$paste,axis:.vertical)
                            .lineLimit(4...10).autocorrectionDisabled()
                        if paste.isEmpty { Button("填入格式示例") { paste = CourseText.sample } }
                        Button("校对这些课程") {
                            let input = paste
                            work.run({ try CourseText.parse(input) }) { review = .rows($0,nil) }
                        }.disabled(paste.isEmpty)
                    }
                } header: { Text("接收课表") } footer: {
                    Text("支持 Excel (.xlsx)、CSV、TSV、文字、日历 (.ics) 和两端可编辑的 JSON 课表。选择后先逐行核对，再决定是否导入。")
                }
                Section {
                    Toggle("包含教师与备注",isOn:$details)
                    Button { export("json") } label: {
                        Label("分享可编辑课表",systemImage:"arrow.left.arrow.right")
                    }
                    Button { export("csv") } label: { Label("导出 CSV 表格",systemImage:"tablecells") }
                    Toggle("日历文件保留提醒",isOn:$alarms)
                    Button { export("ics") } label: { Label("导出到系统日历",systemImage:"calendar.badge.plus") }
                        .disabled(term.courses.isEmpty)
                } header: { Text("分享与备份") } footer: {
                    Text("只导出这个学期。分享前请确认教室和上课时间是否适合提供给接收人。")
                }
            }
            .navigationTitle("导入与分享").navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement:.cancellationAction) { UniBarButton(.close) { dismiss() } } }
            .uniNavigationDestination(item:$review) { candidate in preview(candidate) }
            .uniNavigationDestination(isPresented:Binding(get:{ scan != nil },set:{ if !$0 { scan = nil } })) {
                if let scan {
                    CourseGridScanner(photo:scan,term:term) { rows in scannedReview = .rows(rows,scan) }
                        .id(scan.id)
                        .uniNavigationDestination(item:$scannedReview) { candidate in preview(candidate) }
                }
            }
            .uniConfirmationDialog("选择工作表",isPresented:$sheetMenu,titleVisibility:.visible) {
                ForEach(sheets) { sheet in
                    Button("\(sheet.name)  ·  \(sheet.rows.count) 行") {
                        work.run({ try sheet.parse() }) { review = .rows($0,nil) }
                    }
                }
            }
            .fileImporter(isPresented:$choosing,allowedContentTypes:types) { selected in
                do { try open(selected.get()) } catch { work.failed(error) }
            }
            .onChange(of:photo) { _, selection in
                guard let selection else { return }
                photo = nil
                work.run({
                    guard let bytes = try await selection.loadTransferable(type:Data.self) else {
                        throw ToolIssue("截图读取失败")
                    }
                    return try ToolPhoto(bytes)
                }) { scan = $0 }
            }
            .toolFlow(work)
        }
    }

    private func preview(_ candidate:TransferCandidate) -> some View {
        CoursePreview(term:term,candidate:candidate) { value in
            try commit(value)
            dismiss()
        }
        .id(candidate.id)
    }

    private func open(_ url:URL) throws {
        let base = term
        let type = url.pathExtension.lowercased()
        work.run({
            let data = try Data.toolInput(url,maxBytes:4*1024*1024)
            switch type {
            case "xlsx": return try TransferCandidate.pages(CourseSheetInput.readWorkbook(data))
            case "json": return try TransferCandidate.term(CourseExchange.imported(data))
            case "ics": return try TransferCandidate.rows(CourseCalendar.read(data,term:base),nil)
            default:
                let unicode = data.starts(with:[0xfe,0xff]) || data.starts(with:[0xff,0xfe])
                let raw = String(data:data,encoding:unicode ? .utf16 : .utf8)
                guard let raw, !raw.contains("\0") else { throw ToolIssue("请将文字另存为 UTF-8 后再导入") }
                return try TransferCandidate.rows(CourseText.parse(raw),nil)
            }
        }) { candidate in
            switch candidate.payload {
            case .pages(let options):
                if options.count == 1, let page = options.first {
                    do { review = try .rows(page.parse(),nil) } catch { work.failed(error) }
                } else { sheets = options; sheetMenu = true }
            default: review = candidate
            }
        }
    }

    private func export(_ kind:String) {
        let base = term
        let include = details
        let alerts = alarms
        work.generate {
            let data: Data
            switch kind {
            case "ics": data = try CourseExchange.calendar(base,details:include,alarms:alerts)
            case "csv": data = try CourseExchange.csv(base,details:include)
            default: data = try CourseExchange.editable(base,details:include)
            }
            let sections = base.courses.map {
                [$0.name,"周" + CampusTerm.weekdays[$0.day-1],"\($0.first)-\($0.last) 节",$0.weekLabel,$0.place,
                 include ? $0.teacher : "", include ? $0.notes : ""].filter { !$0.isEmpty }.joined(separator:"   ")
            }
            return ToolOutput(name:"学期课表." + kind,data:data,caption:"\(base.name)  ·  \(base.courses.count) 门课",
                              previewText:sections.joined(separator:"\n\n"))
        }
    }
}

struct TransferCandidate: Identifiable, Hashable {
    enum Payload {
        case pages([CourseSheetInput])
        case term(CampusTerm)
        case lines([CourseImportLine],ToolPhoto?)
    }
    let id = UUID()
    let payload: Payload
    static func pages(_ data:[CourseSheetInput]) -> Self { Self(payload:.pages(data)) }
    static func term(_ value:CampusTerm) -> Self { Self(payload:.term(value)) }
    static func rows(_ rows:[CourseImportLine],_ photo:ToolPhoto?) -> Self { Self(payload:.lines(rows,photo)) }
    static func ==(a:Self,b:Self) -> Bool { a.id == b.id }
    func hash(into hasher:inout Hasher) { hasher.combine(id) }
}
