import Foundation

/// File visibility is verified separately; only its uploader can review all
/// of their conversations about it. A moderator's delete grant is unrelated.
public struct ChannelFileContact: Equatable, Sendable {
    public let fileID, circleID: Int64
    private let authorID: Int64
    private let authorUID: String
    public let inquiry: ResourceInquiry?
    public var inbox: SourceIntent? { inquiry == nil ? .resource(fileID) : nil }
    public var label: String { inquiry == nil ? "查看文件咨询" : "咨询上传者" }

    public init?(file: ChannelFile, viewer: Int64?) {
        guard let viewer, viewer > 0, file.id > 0, file.circleId > 0, file.author.id > 0,
              !file.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        fileID = file.id
        circleID = file.circleId
        authorID = file.author.id
        authorUID = file.author.uid
        if authorID == viewer {
            inquiry = nil
        } else {
            guard let draft = ResourceInquiry(file:file,viewer:viewer) else { return nil }
            inquiry = draft
        }
    }
}

public enum ChannelDocument {
    public static func noteName(_ title: String) -> String {
        let unsafe = CharacterSet(charactersIn:"/\\:<>*?|\"")
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"."))
        var stem = ""
        for scalar in title.unicodeScalars {
            if scalar == ".", stem.last == "." { continue }
            if unsafe.contains(scalar) || scalar.properties.generalCategory == .format ||
                scalar.properties.generalCategory == .control { stem.append("_") }
            else { stem.unicodeScalars.append(scalar) }
        }
        stem = stem.trimmingCharacters(in:trim)
        if stem.lowercased().hasSuffix(".md") { stem = String(stem.dropLast(3)).trimmingCharacters(in:trim) }
        return (stem.isEmpty ? "圈内笔记" : stem) + ".md"
    }

    public static func validate(name: String, bytes: Data) throws -> String {
        guard !name.unicodeScalars.contains(where:{ $0.properties.generalCategory == .format }) else {
            throw APIError.server(code:"FILE_NAME",message:"文件名含隐藏字符，请重命名后再试。",status:400)
        }
        let file: RoomFile
        do { file = try RoomFile(name:name,data:bytes) }
        catch {
            throw APIError.server(code:"FILE",message:"请选择 5 MB 以内的 PDF、UTF-8 文本或 Markdown 笔记，检查内容和文件名。",status:400)
        }
        if file.type == "application/pdf" {
            let prefix = Array(bytes.prefix(8))
            guard prefix.count == 8, (49...50).contains(prefix[5]), prefix[6] == 46,
                  (48...57).contains(prefix[7]) else {
                throw APIError.server(code:"FILE",message:"PDF 版本信息不完整。",status:400)
            }
        } else if String(decoding:bytes,as:UTF8.self).unicodeScalars.contains(where:{ (127...159).contains($0.value) }) {
            throw APIError.server(code:"FILE",message:"请使用 UTF-8 编码的纯文本。",status:400)
        }
        return file.type
    }
}

/// Only bare, local text is interpreted. Links, HTML and embedded images
/// are rendered verbatim and cannot issue a network request.
public struct ChannelTextPage: Identifiable, Sendable {
    public enum Line: Equatable, Sendable {
        case heading(Int,String), quote(String), bullet(String), code(String), text(String)
    }
    public let id: Int
    public let raw: String
    private let fenced: Bool
    private let continuation: Bool

    public static func pages(_ text: String, limit: Int = 2200) -> [Self] {
        var result = [Self]()
        var start = text.startIndex
        var fenced = false, continuation = false
        let span = max(8,limit)
        while start < text.endIndex {
            let half = text.index(start,offsetBy:span/2,limitedBy:text.endIndex) ?? text.endIndex
            var end = text.index(half,offsetBy:span-span/2,limitedBy:text.endIndex) ?? text.endIndex
            if end != text.endIndex, let last = text[half..<end].lastIndex(where:\.isNewline) {
                end = text.index(after:last)
            }
            let raw = String(text[start..<end])
            let page = Self(id:result.count,raw:raw,fenced:fenced,continuation:continuation)
            result.append(page)
            for (offset, line) in raw.split(omittingEmptySubsequences:false,whereSeparator:\.isNewline).enumerated() {
                if !(offset == 0 && continuation), line.drop(while:\.isWhitespace).hasPrefix("\u{60}\u{60}\u{60}") {
                    fenced.toggle()
                }
            }
            continuation = raw.last?.isNewline != true
            start = end
        }
        return result
    }

    public var reading: [Line] {
        var code = fenced
        var lines = raw.split(omittingEmptySubsequences:false,whereSeparator:\.isNewline)
        if raw.last?.isNewline == true { lines.removeLast() }
        return lines.enumerated().compactMap { offset, part in
            let line = String(part)
            if continuation && offset == 0 { return code ? .code(line) : .text(line) }
            if part.drop(while:\.isWhitespace).hasPrefix("\u{60}\u{60}\u{60}") { code.toggle(); return nil }
            if code { return .code(line) }
            let depth = line.prefix(while: { $0 == "#" }).count
            if (1...6).contains(depth), line.dropFirst(depth).first == " " {
                return .heading(depth,String(line.dropFirst(depth+1)))
            }
            if line.hasPrefix("> ") { return .quote(String(line.dropFirst(2))) }
            if line.hasPrefix("- ") || line.hasPrefix("* ") { return .bullet(String(line.dropFirst(2))) }
            return .text(line)
        }
    }
}
