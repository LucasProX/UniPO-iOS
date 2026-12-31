import Foundation

/// Authored reading prompts. These records never claim eligibility or change a plan.
public struct GuideChecklist: Decodable {
    public struct Point: Decodable {
        public let label, hint, ask: String
    }
    public struct Sheet: Decodable {
        public let name, office, phrase: String
        public let steps: [Point]

        public func search(school:String) -> String {
            [school.trimmingCharacters(in:.whitespacesAndNewlines),phrase].filter { !$0.isEmpty }.joined(separator:" ")
        }
        public func focus(_ marks:Set<Int>) -> String {
            steps.indices.filter { !marks.contains($0) }.map { steps[$0].label }.joined(separator:"、")
        }
        public func question(checked:Set<Int>, classmates:Bool, background:String = "") -> String {
            let remaining=steps.indices.filter { !checked.contains($0) }
            guard !remaining.isEmpty else { return "" }
            let greeting=classmates ? "想请教一下大家，关于\(name)，还有\(remaining.count)个地方没弄清。" :
                "您好！" + (background.isEmpty ? "" : "我是\(background)的学生。") + "想向您了解一下\(name)。"
            let lines=remaining.enumerated().map { "\($0.offset+1). \(steps[$0.element].ask)？" }
            let closing=classmates ? "如果有本期通知，能分享一下标题或出处吗？谢谢！" : "方便的话，请告诉我在哪里能查到本期原文。谢谢！"
            return ([greeting]+lines+[closing]).joined(separator:"\n")
        }
        public func proposedDraft(topic:String, year:Int, marks:Set<Int>) -> StoryDraft? {
            let body=question(checked:marks,classmates:true)
            guard !body.isEmpty else { return nil }
            var draft=StoryDraft(topic:topic,question:true,year:year)
            draft.title="哪里能查到\(name)的最新要求？"
            draft.content=body
            return draft
        }
    }

    public let revision:Int
    public let topics:[String:Sheet]
    public static func load(in bundle:Bundle = .main) -> GuideChecklist? {
        guard let url=bundle.url(forResource:"GuideChecks",withExtension:"json"),
              let data=try? Data(contentsOf:url),
              let library=try? JSONDecoder().decode(GuideChecklist.self,from:data), library.revision>0 else { return nil }
        return library
    }
    public static func background(_ map:PathwayMap) -> String {
        let year=map.entryYear.flatMap { (1950...2200).contains($0) ? "\($0)级" : nil }
        return [year,map.major].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" ")
    }
}

/// The owner, school and API server are part of the notebook directory. These keys
/// only determine which edition of this topic a checkmark applies to.
public struct GuideProgress: Codable, Equatable {
    public typealias Row=PrivateNotebook.Entry<GuideProgress>

    public struct Edition: Codable, Equatable {
        public let slug:String
        let period,revision,version:Int
        let college,major:Int64?
        let entryYear:Int?
        let ruleID:Int64?
        let ruleVersion:Int?
        let active:Bool

        public init(topic:PathwayTopic,revision:Int,college:Int64?,major:Int64?,entryYear:Int?,now:Date) {
            var cal=Calendar(identifier:.gregorian)
            cal.timeZone=TimeZone(secondsFromGMT:8*3600)!
            let month=cal.component(.month,from:now)
            let year=cal.component(.year,from:now)
            period=year*2 + (month == 1 ? -1 : month >= 8 ? 1 : 0)
            self.revision=revision
            slug=topic.id
            version=topic.version
            self.college=college
            self.major=major
            self.entryYear=entryYear
            ruleID=topic.rule?.id
            ruleVersion=topic.rule?.version
            active=topic.rule?.usable(at:now) == true
        }
    }
    public let edition:Edition
    public let checked:Set<Int>

    public init(edition:Edition,checked:Set<Int>) {
        self.edition=edition
        self.checked=checked.filter { (0..<3).contains($0) }
    }
    public func marks(for edition:Edition) -> Set<Int> {
        self.edition == edition ? checked.filter { (0..<3).contains($0) } : []
    }

    @MainActor public static func row(for slug:String,in space:PrivateNotebook.Space,notes:PrivateNotebook) throws -> Row? {
        guard space.owner>0 && space.school>0 else { throw CocoaError(.fileReadNoPermission) }
        for id in try notes.ids(space:space,shelf:.guideChecks) {
            if let row=try notes.read(Self.self,space:space,shelf:.guideChecks,id:id),row.value.edition.slug==slug { return row }
        }
        return nil
    }
    @MainActor public func save(in space:PrivateNotebook.Space,notes:PrivateNotebook,previous:Row?) throws -> Row? {
        guard space.owner>0 && space.school>0 else { throw CocoaError(.fileWriteNoPermission) }
        if let previous {
            guard previous.value.edition.slug == edition.slug else { throw CocoaError(.fileWriteUnknown) }
        } else if try Self.row(for:edition.slug,in:space,notes:notes) != nil {
            throw CocoaError(.fileWriteFileExists)
        }
        if checked.isEmpty {
            if let previous { try notes.remove(previous,space:space,shelf:.guideChecks) }
            return nil
        }
        return try notes.save(self,space:space,shelf:.guideChecks,previous:previous)
    }
}
