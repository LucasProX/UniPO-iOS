import Foundation

/// Coordinates use the unrotated image's top-left corner and range from 0 to 1.
public struct CourseScan: Equatable, Sendable {
    public var left = 0.10
    public var top = 0.11
    public var right = 0.99
    public var bottom = 0.97
    public var columns = 7
    public var rows = 6
    public var first = 1
    public var periods = 2

    public init() {}

    public struct Text: Equatable, Sendable {
        public let x,y: Double
        public let content:String
        public init(x:Double,y:Double,content:String) { self.x = x;self.y = y;self.content = content }
    }

    public func validate(in term:CampusTerm) throws {
        guard (0...1).contains(left), (0...1).contains(right), (0...1).contains(top), (0...1).contains(bottom),
              right-left > 0.1,bottom-top > 0.1, (1...7).contains(columns), (1...16).contains(rows),
              (1...4).contains(periods), (1...16).contains(first) else { throw ToolIssue("请检查识别范围") }
        guard first+rows*periods-1 <= term.hours.count else {
            throw ToolIssue("最后一行超过第 \(term.hours.count) 节。请调整行数、每格节数或学期作息。")
        }
    }

    public func group(_ words:[Text],term:CampusTerm) throws -> [CourseImportLine] {
        try validate(in:term)
        guard words.count <= 4096 else { throw ToolIssue("截图中的文本太多，请截取课表主体") }
        var boxes = [Int:[Text]]()
        for word in words {
            guard word.x >= left, word.x < right, word.y >= top, word.y < bottom,
                  !word.content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { continue }
            let c = min(columns-1,Int((word.x-left)/(right-left)*Double(columns)))
            let r = min(rows-1,Int((word.y-top)/(bottom-top)*Double(rows)))
            boxes[r*columns+c,default:[]].append(word)
        }
        guard !boxes.isEmpty else { throw ToolIssue("识别区域内没有读到文字，请调整范围或换一张清晰截图") }
        return boxes.keys.sorted().map { index in
            let r = index / columns
            let c = index % columns
            let start = first+r*periods
            let hours = "\(start)-\(start+periods-1)"
            let raw = (boxes[index] ?? []).sorted { ($0.y,$0.x) < ($1.y,$1.x) }.map(\.content).joined(separator:"\n")
            return CourseText.gridEntry(raw,label:"周\(CampusTerm.weekdays[c])  ·  \(hours) 节",day:c+1,periods:hours)
        }
    }
}
