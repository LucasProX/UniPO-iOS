import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct CourseSheetInput: Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let rows: [[String]]
    public let merged: [String:Int]

    public func parse() throws -> [CourseImportLine] { try CourseText.parse(rows:rows,merged:merged) }

    public static func readWorkbook(_ bytes:Data) throws -> [CourseSheetInput] {
        let parts = try CourseWorkbookArchive(bytes).extract()
        let words = WorksheetReader()
        if let data = parts["xl/sharedStrings.xml"] { try words.read(data) }
        let book = WorksheetReader()
        if let data = parts["xl/workbook.xml"] { try book.read(data) }
        let pages = parts.keys.filter { $0.hasPrefix("xl/worksheets/") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var output = [CourseSheetInput]()
        var cellCount = 0
        for (i,path) in pages.enumerated() {
            try Task.checkCancellation()
            let sheet = WorksheetReader(shared:words.words)
            guard let data = parts[path] else { continue }
            try sheet.read(data)
            guard !sheet.values.isEmpty else { continue }
            cellCount += (sheet.lastRow + 1) * (sheet.lastColumn + 1)
            guard cellCount <= 200000 else { throw ToolIssue("工作簿范围过大，请先只保留课程区域") }
            let rows = (0...sheet.lastRow).map { row -> [String] in
                let values = sheet.values[row] ?? [:]
                return (0...sheet.lastColumn).map { values[$0] ?? "" }
            }
            let name = book.names.indices.contains(i) ? book.names[i] : "工作表 \(i+1)"
            output.append(.init(id:i, name:name, rows:rows, merged:sheet.merged))
        }
        guard !output.isEmpty else { throw ToolIssue("没有找到含课程的工作表") }
        return output
    }
}

private final class WorksheetReader: NSObject, XMLParserDelegate {
    var lastRow = 0
    var lastColumn = 0
    var values = [Int:[Int:String]]()
    var merged = [String:Int]()
    var words = [String]()
    var names = [String]()
    private let shared: [String]
    private var cell: (row:Int,column:Int)?
    private var kind = ""
    private var inWord = false
    private var inText = false
    private var buffer = ""
    private var depth = 0
    private var count = 0
    private var message: String?
    private var totalText = 0

    init(shared:[String] = []) { self.shared = shared }

    func read(_ data:Data) throws {
        guard let text = String(data:data,encoding:.utf8), !text.contains("\u{0}"),
              text.range(of:"<!DOCTYPE",options:.caseInsensitive) == nil,
              text.range(of:"<!ENTITY",options:.caseInsensitive) == nil else { throw ToolIssue("不能读取含外部声明的工作表") }
        let parser = XMLParser(data:data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), message == nil, depth == 0 else { throw ToolIssue(message ?? "工作表结构不完整") }
    }

    private func stop(_ parser:XMLParser,_ why:String) {
        message = why
        parser.abortParsing()
    }

    private func position(_ text:String) -> (Int,Int)? {
        let column = text.utf8.prefix { (65...90).contains($0) }
        guard (1...3).contains(column.count), text.utf8.count <= 9,
              let row = Int(text.dropFirst(column.count)), (1...2000).contains(row) else { return nil }
        let index = column.reduce(0) { $0 * 26 + Int($1) - 64 }
        guard (1...128).contains(index) else { return nil }
        return (row-1,index-1)
    }

    func parser(_ parser: XMLParser, didStartElement tag: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attr: [String:String] = [:]) {
        depth += 1
        if depth > 48 || Task.isCancelled { stop(parser,"工作表层级过深或已取消"); return }
        switch tag {
        case "sheet":
            if let name = attr["name"] { names.append(String(name.prefix(80))) }
        case "si": inWord = true; buffer = ""
        case "c":
            count += 1
            guard count <= 40000 else { stop(parser,"有效单元格过多，请只保留课表区域"); return }
            cell = position(attr["r"] ?? "")
            kind = attr["t"] ?? ""
            buffer = ""
        case "t","v": inText = true
        case "mergeCell":
            let parts = attr["ref"]?.components(separatedBy:":") ?? []
            if parts.count == 2, let a = position(parts[0]), let b = position(parts[1]), a.1 == b.1, b.0 > a.0 {
                merged["\(a.0):\(a.1)"] = b.0
            }
        default: break
        }
    }

    func parser(_ parser:XMLParser,foundCharacters string:String) {
        guard inText else { return }
        if buffer.utf8.count + string.utf8.count > 16384 { stop(parser,"有单元格内容过长"); return }
        buffer += string
    }

    func parser(_ parser:XMLParser,didEndElement tag:String,namespaceURI:String?,qualifiedName qName:String?) {
        depth -= 1
        switch tag {
        case "t","v": inText = false
        case "si":
            guard inWord, words.count < 40000 else { stop(parser,"工作表文本数量过多");return }
            words.append(buffer)
            inWord = false
            buffer = ""
        case "c":
            defer { cell = nil; buffer = ""; kind = "" }
            if kind == "s" {
                guard let index = Int(buffer), shared.indices.contains(index) else {
                    stop(parser,"工作表文字索引无效"); return
                }
                buffer = shared[index]
            }
            let value = buffer.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            totalText += value.utf8.count
            guard totalText <= 8*1024*1024, let cell, values[cell.row]?[cell.column] == nil else {
                stop(parser,"重复单元格或数据超出范围，请只选择课程区域");return
            }
            lastRow = max(lastRow,cell.row)
            lastColumn = max(lastColumn,cell.column)
            values[cell.row,default:[:]][cell.column] = value
        default: break
        }
    }
}
