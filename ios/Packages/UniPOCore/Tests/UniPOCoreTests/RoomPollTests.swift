import Foundation
import XCTest
@testable import UniPOCore

final class RoomPollTests: XCTestCase {
    private let now = ActivityTime.parse("2026-09-01T08:00:00+08:00")!
    private func line(_ id:Int64 = 101, version:Int = 1, number:Int = 1, mode:String = "TIME",
                      closed:Bool = false, manage:Bool = true) throws -> RoomLine {
        var json = CampusGroupTests.jsonLine(id)
        json["kind"] = "POLL"
        let items:[[String:Any]] = (1...3).map { i in
            ["number":i,"selected":number == i,"votes":i == 3 ? 0 : i,
             "startsAt":"2026-09-0\(i+1)T16:00:00+08:00"]
        }
        var poll:[String:Any] = ["mode":mode,"minutes":45,"endsAt":"2026-09-02T12:00:00+08:00",
                                "canEnd":manage && !closed,"voters":2,"version":version,"options":items]
        if closed { poll["closedAt"] = "2026-09-01T07:00:00+08:00"; poll["chosen"] = 2 }
        json["poll"] = poll
        return try JSONDecoder().decode(RoomLine.self,from:JSONSerialization.data(withJSONObject:json))
    }
    func testTimeCheckIsLocalAndOnlyChoiceNumbersAndVersionLeave() throws {
        let message = try line()
        let poll = try XCTUnwrap(message.poll)
        XCTAssertEqual(message.preview,"[群投票] 有新练习")
        let place = try XCTUnwrap(poll.options.first?.start)
        let a = StudyBlock(id:"A",title:"一段私密安排",start:place.addingTimeInterval(-1800),minutes:30)
        let b = StudyBlock(id:"B",title:"某课程",start:place.addingTimeInterval(2699),minutes:20)
        let c = StudyBlock(id:"C",title:"某地点",start:place.addingTimeInterval(2700),minutes:10)
        XCTAssertFalse(poll.options[0].conflicts(minutes:45,with:[a,c]))
        XCTAssertTrue(poll.options[0].conflicts(minutes:45,with:[b]))
        let request = try poll.ballot([2,1])
        XCTAssertEqual(Set(request.keys),["choices","version"])
        XCTAssertEqual(request["choices"] as? [Int],[1,2])
        XCTAssertEqual(request["version"] as? Int,1)
        XCTAssertEqual(try poll.ballot([])["choices"] as? [Int],[])
        XCTAssertThrowsError(try poll.ballot([4]))
    }
    func testAnotherMemberVotingPreservesMyEditAndNewPersonalVersionResetsIt() throws {
        let message = try line()
        var selection = RoomSelection()
        selection.accept(message,at:now)
        selection.toggle(2,line:message,at:now)
        selection.accept(try line(),at:now)
        XCTAssertEqual(selection.picks,[1,2])
        selection.accept(try line(version:2,number:2),at:now)
        selection.toggle(1,line:message,at:now)
        XCTAssertEqual(selection.picks,[2])
        selection.accept(try line(102,version:2,number:3),at:now)
        XCTAssertEqual(selection.picks,[3])
        selection.accept(try line(102,version:2,closed:true),at:now)
        XCTAssertEqual(selection.picks,[1])
    }
    func testOneSelectionAndTimeDecisionAfterDeadline() throws {
        let one = try XCTUnwrap(line(mode:"ONE").poll)
        XCTAssertThrowsError(try one.ballot([1,2]))
        XCTAssertEqual(one.toggle(2,in:[1]),[2])
        XCTAssertEqual(one.toggle(1,in:[1]),[])
        let poll = try XCTUnwrap(line().poll)
        let deadline = try XCTUnwrap(ActivityTime.parse(poll.endsAt))
        XCTAssertTrue(poll.ended(at:deadline))
        XCTAssertEqual(poll.candidates(at:deadline).map(\.number),[2,1])
        XCTAssertEqual(poll.candidates(at:deadline.addingTimeInterval(14400)).map(\.number),[2])
        XCTAssertEqual(try line(manage:false).poll?.candidates(at:now),[])
        XCTAssertEqual(try line(closed:true).poll?.decision?.number,2)
        XCTAssertEqual(try line(closed:true).poll?.candidates(at:now),[])
    }
    func testDraftNormalizesValidTimesAndDoesNotLeakInactiveFields() throws {
        let due = now.addingTimeInterval(3600)
        let a = now.addingTimeInterval(4000), b = now.addingTimeInterval(7500)
        let draft = try NewRoomPoll(title:"  练习 ",mode:.time,end:due,labels:["私有","草稿"],times:[b,a],now:now)
        XCTAssertEqual(draft.times,[NewRoomPoll.minute(a),NewRoomPoll.minute(b)])
        XCTAssertEqual(draft.title,"练习")
        XCTAssertEqual(draft.body["clientKey"] as? String,draft.id)
        XCTAssertEqual(draft.labels,[])
        let rows = try XCTUnwrap(draft.body["options"] as? [[String:String]])
        XCTAssertTrue(rows.allSatisfy { Array($0.keys) == ["startsAt"] })
        let survey = try NewRoomPoll(title:"讨论",mode:.many,end:due,labels:["甲"," 乙"],times:[a,b],now:now)
        XCTAssertEqual(survey.minutes,0)
        XCTAssertEqual(survey.times,[])
        XCTAssertEqual(survey.options,["甲","乙"])
        XCTAssertThrowsError(try NewRoomPoll(title:"讨论",mode:.one,end:due,labels:[" a","A"],now:now))
        XCTAssertThrowsError(try NewRoomPoll(title:"测试",mode:.time,end:due,times:[a,a.addingTimeInterval(1)],now:now))
        XCTAssertThrowsError(try NewRoomPoll(title:"测试",mode:.time,end:due,minutes:16,times:[a,b],now:now))
        XCTAssertThrowsError(try NewRoomPoll(title:"测试",mode:.time,end:due,times:[now,b],now:now))
        XCTAssertThrowsError(try NewRoomPoll(title:"测试",mode:.time,end:due,times:[a,now.addingTimeInterval(46*86400)],now:now))
        XCTAssertThrowsError(try NewRoomPoll(title:"不\n合法",mode:.one,end:due,labels:["1","2"],now:now))
    }
}
