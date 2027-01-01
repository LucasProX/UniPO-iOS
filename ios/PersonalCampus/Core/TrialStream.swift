import Foundation

extension TrialCampus {
    func seedStream() {
        state["posts"] = starterPosts()
        state["comments"] = starterComments()
        state["saved:108:1"] = true
    }

    private func starterPosts() -> [TrialRow] {
        var posts = [TrialRow]()
        func add(_ id: Int64, _ owner: Int64, _ lane: CampusLane, _ title: String, _ text: String,
                 _ images: [String] = [], board: String = "school", likes: Int = 0,
                 extras: TrialRow = [:]) {
            let date = iso(id == 123 ? -480 : -Double(112-id)*360)
            var row: TrialRow = ["id":id,"authorId":owner,"board":board,"sourceType":"student","title":title,
                        "content":text,"images":images.map{"sample:"+$0},"tags":[lane.title],"lane":lane.rawValue,
                        "status":"published","createdAt":date,"publishedAt":date,"likeCount":likes,
                        "favoriteCount":likes/5,"shareCount":likes/8,"author":author(owner)]
            row.merge(extras) { _,new in new }
            posts.append(row)
        }
        func helper(_ kind: String, _ place: String = "", _ category: String = "", _ capacity: Int = 0) -> TrialRow {
            ["kind":kind,"place":place,"category":category,"state":"OPEN","capacity":capacity,"joined":0,"waiting":0,
             "moment":iso(kind == "BUDDY" ? 72000:-1800),"version":1]
        }
        add(111,2,.fun,"图二你下来","我在墙底下蹲了十分钟，它就这么看了我十分钟",
            ["sleepy","blackcat","calico"],likes:128)
        add(123,17,.item,"谁的校园卡落在二食堂了","刚捡到，交给一楼卖馄饨的阿姨了",
            likes:4,extras:["wall":helper("FOUND","二食堂一楼","校园卡")])
        add(110,3,.question,"计科大一能报四级吗","室友说得等大二，可我高中同学在隔壁学校已经报上了。咱学校在哪看啊",
            board:"major",likes:26,extras:["guide":"cet4","guideTitle":"大学英语四级","wall":helper("QUESTION")])
        add(109,7,.daily,"早八唯一的好处","七点二十的校车，窗户擦了半天才拍清楚",["gold"],likes:87)
        add(108,6,.club,"周六下午还有两个空位","图书馆二楼帮大家改实习简历。上次有同学带了份空的来，最后也写满了一页，没写完的也可以来",["laptop"],
            board:"major",likes:49,extras:["guide":"internship","guideTitle":"第一次实习怎么准备"])
        add(107,5,.daily,"二食堂这个面有人吃过吗","加个蛋刚好十块。阿姨说微辣，我现在喝完一整瓶冰水了",["food"],likes:33)
        add(106,8,.letter,"致艺术楼门口的蓝伞同学","谢谢你把我丢在长椅上的速写本送回了门卫室。希望你也遇见好天气。",likes:63,extras:["tags":["表白墙","感谢"]])
        add(105,3,.buddy,"明晚东场三打三 缺俩","八点，靠看台那个半场。球我带",["basket"],likes:15,extras:["wall":helper("BUDDY","东区篮球场","运动",2)])
        add(104,6,.club,"昨晚讲的那道题","最后十分钟没听到的看群文件，补了个不递归的写法",board:"college",likes:39)
        add(103,10,.item,"设计楼门口捡到一串钥匙","放一楼值班室了，去拿的时候跟叔叔说下挂件长啥样",likes:11,extras:["wall":helper("FOUND","设计楼一楼","钥匙")])
        add(102,11,.other,"图书馆二楼今晚开到十一点","刚问过前台了，十点以后从南门出",board:"college",likes:18)
        add(101,1,.daily,"有没有人也跑错过楼","博学楼和博雅楼到底是谁起的名啊",likes:5)
        return posts
    }

    private func starterComments() -> [TrialRow] {
        func comment(_ id: Int64, _ post: Int64, _ owner: Int64, _ text: String, _ age: TimeInterval,
                     _ likes: Int, parent: Int64? = nil) -> TrialRow {
            var row: TrialRow = ["id":id,"postId":post,"authorId":owner,"rootId":parent == nil ? id : 201,
                                 "content":text,"createdAt":iso(-age),"likeCount":likes,"status":"published"]
            row["parentId"] = parent
            return row
        }
        return [
            comment(201,111,12,"所以最后谁先走的",260,26),
            comment(202,111,2,"我，腿麻了",180,13,parent:201),
            comment(203,111,16,"笑死 我上周也蹲过它",120,4,parent:202),
            comment(204,111,8,"图三今天在东门蹭了我一裤子毛",80,7),
            comment(205,110,6,"搜教务处这学期的报名通知，往下翻有个报考对象",540,12),
            comment(206,111,14,"第一只叫年糕！",67,5),
            comment(207,111,18,"这角度 感觉是它在拍你",44,2),
            comment(208,123,13,"是不是靠窗那排？我室友刚回去找了",175,1),
            comment(209,110,15,"去年我是大一下报的，得看咱院这次怎么写",301,6),
            comment(210,109,12,"我坐校车另一边 什么也没看到🥲",640,5),
            comment(211,108,15,"能带电脑直接改吗",790,1),
            comment(212,107,17,"你下次说不要辣 她那个酱里本来就有辣椒",1120,9),
            comment(213,101,16,"我还在博雅楼听了半节会计",2032,3)
        ]
    }

    /// Only the reserved, unedited starter rows qualify. Keep the actual
    /// authors and IDs of existing conversations, including linked replies.
    func upgradeStudentPosts(adding classmates: Set<Int64>) {
        let prior: [Int64:(String,String)] = [
            111:("图书馆的三位监考老师","期末周，图书馆门口的三位监考老师都到齐了。你们觉得哪位最严格？"),
            110:("大一可以报四级吗？","计科大一，有人说第一年不能报，也有人说能报。在哪能查到我们学校的规定？"),
            109:("今天的晚霞","下课走到操场，刚好赶上了今天最后一班日落。"),
            108:("实习简历别等到投递前一天才写","面试官追问得最多的，是项目里哪一处是我改的、改完快了多少。周六在图书馆一起改简历。"),
            107:("二食堂新开的面档","加一个溏心蛋刚好十块，十一点半之前不用排队。"),
            105:("明晚八点，东场还缺两位","半场三对三，带个球就行，新手也欢迎。"),
            104:("算法分享会的资料已经整理好","欢迎加入代码研习社，每周三一起做项目。"),
            103:("设计楼门口捡到一串钥匙","已经交到一楼值班室，请带着钥匙扣的特征来认领。"),
            102:("期末自习室开放时间","图书馆二楼延时到晚上十一点。离开时记得带走自己的东西。"),
            101:("我的第一份课表","终于把上课地点和周次都理清楚了。")
        ]
        var posts = rows("posts")
        var touched = Set<Int64>()
        for sample in starterPosts() {
            let id = sample.localID(), owner = sample.localID("authorId")
            guard isCampusSample(owner) else { continue }
            if id == 123 {
                guard classmates.contains(owner), !posts.contains(where: { $0.localID() == id }) else { continue }
                let anchor = posts.firstIndex { $0.localID() == 111 }
                posts.insert(sample, at:anchor.map { $0 + 1 } ?? posts.count)
            } else {
                guard let (title,body) = prior[id], let index = posts.firstIndex(where: { $0.localID() == id }) else { continue }
                let old = posts[index]
                // The old daily post shared a sunset with the photography circle.
                // A different photo, even with the original text, belongs to the user.
                let beforeImages = id == 109 ? ["sample:sunset"] : sample["images"] as? [String]
                guard old.localID("authorId") == owner, old.localText("status") == "published",
                      old["editedAt"] == nil, old.localText("title") == title, old.localText("content") == body,
                      old["images"] as? [String] == beforeImages,
                      old.localText("board") == sample.localText("board"), old.localText("lane") == sample.localText("lane") else { continue }
                posts[index].trCopy(sample, ["title","content","author","images"])
                if (id == 111 && old["labels"] as? [String] == ["青岚猫猫图鉴"]) ||
                    (id == 109 && old["labels"] as? [String] == ["摄影"]) {
                    posts[index]["labels"] = nil
                }
            }
            touched.insert(id)
        }
        state["posts"] = posts
        let original: [Int64:(Int64,String)] = [
            201:(1,"中间那位，已经盯着我写完两页了。"), 202:(2,"它只接受小鱼干交卷。"),
            203:(6,"难怪我交的答题卡被拍回来了。"), 204:(8,"最后那位已经困了。"),
            205:(6,"先查本学期教务处的报名通知。我把查询路径放在成长指南里了。")
        ]
        var comments = rows("comments")
        for sample in starterComments() where touched.contains(sample.localID("postId")) {
            let id = sample.localID()
            if let (owner,text) = original[id] {
                guard isCampusSample(owner), let index = comments.firstIndex(where: { $0.localID() == id }) else { continue }
                let old = comments[index]
                guard old.localID("authorId") == owner, old.localText("content") == text,
                      old.localText("status") == "published", old["editedAt"] == nil,
                      ["postId","rootId","parentId"].allSatisfy({ old.localID($0) == sample.localID($0) }) else { continue }
                comments[index]["content"] = sample["content"]
            } else if classmates.contains(sample.localID("authorId")), !comments.contains(where:{ $0.localID() == id }) {
                comments.append(sample)
            }
        }
        state["comments"] = comments
    }

    /// The IDs below are reserved for the offline album. Local creations start
    /// above 100000. Deleted, edited and previously seen rows remain untouched.
    func addCampusMoments() {
        let needsPhotos = !state.localFlag("photoEdition2")
        let needsLetters = !state.localFlag("letterEdition1")
        guard needsPhotos || needsLetters else { return }
        var posts = rows("posts")
        var comments = rows("comments")
        if needsPhotos, let cat = posts.firstIndex(where: { $0.localID() == 111 && $0.localID("authorId") == 2 &&
            $0.localText("status") == "published" && $0["editedAt"] == nil &&
            ($0["images"] as? [String]) == ["sample:orange","sample:grey","sample:kitten"] }) {
            posts[cat]["images"] = ["sample:sleepy","sample:blackcat","sample:calico"]
        }

        func moment(_ id: Int64, after anchor: Int64?, by owner: Int64, _ lane: CampusLane,
                    _ title: String, _ body: String, photos: [String] = [],
                    likes: Int, extras: TrialRow = [:], replies: [(Int64,String)]) {
            guard !posts.contains(where: { $0.localID() == id }) else { return }
            let previous = anchor.flatMap { id in posts.firstIndex(where: { $0.localID() == id }) }
            let minutes = Int(112 - (anchor ?? 100)) * 6 + 3
            let created = iso(-Double(minutes * 60))
            var post: TrialRow = [
                "id":id, "authorId":owner, "board":"school", "sourceType":"student",
                "title":title, "content":body, "images":photos.map { "sample:" + $0 },
                "tags":[lane.title], "lane":lane.rawValue, "status":"published",
                "createdAt":created, "publishedAt":created, "likeCount":likes,
                "favoriteCount":likes / 7, "shareCount":likes / 11
            ]
            post.merge(extras) { _, new in new }
            posts.insert(post, at: previous.map { $0 + 1 } ?? posts.count)
            for (n, entry) in replies.enumerated() {
                let replyID = 10_000 + id * 10 + Int64(n)
                guard !comments.contains(where:{ $0.localID() == replyID }) else { continue }
                comments.append([
                    "id":replyID, "rootId":replyID, "postId":id, "authorId":entry.0,
                    "content":entry.1, "status":"published", "likeCount":max(1, likes / (8 + n)),
                    "createdAt":iso(-Double((minutes - 2 - n * 3) * 60))
                ])
            }
        }
        if needsPhotos {
            moment(119, after:110, by:8, .daily, "从来没往湖对面走过",
                   "绕远路去上课才发现，这边一排座位都能晒到太阳。顺手拍了两张。",
                   photos:["lakewalk","courtyard"], likes:42, extras:["labels":["绕路回宿舍"]],
                   replies:[(7,"第二张是不是旧图书馆背后？"),(10,"下午三点去，树影会刚好落在窗上。")])
            moment(118, after:109, by:5, .daily, "夜宵投牛肉面一票",
                   "晚课结束从小门出来，拐角那家还开着。要吃凉面的早点去，我前面一位点走了最后一份。",
                   photos:["nightstall"], likes:23, replies:[(3,"还好你说了，我都准备下楼了。")])
            moment(117, after:108, by:11, .question, "第一次实习，简历上的课设怎么写？",
                   "四个人的小组，我负责导入课表和处理重复课。现在只写了一行「负责数据处理」，自己读着都像没干活。",
                   likes:17, extras:["board":"major","guide":"internship","guideTitle":"第一次实习怎么准备",
                                     "wall":["kind":"QUESTION","state":"OPEN","version":1,"capacity":0,"joined":0,"waiting":0] as TrialRow],
                   replies:[(6,"写一条导入失败的例子，再说你怎么让它能重新导入。面试也能顺着讲。"),
                            (1,"我给项目录了半分钟操作，比贴一屏技术名词好讲。")])
            moment(116, after:107, by:7, .daily, "这里真的只听得到翻书声",
                   "靠窗这一列有插座。去二楼记得带外套，坐了半小时才发现空调在头顶。",
                   photos:["quietfloor"], likes:34, replies:[(2,"上次在最里面那张桌子从午饭坐到闭馆。")])
            var exhibition = TrialRow()
            if currentActivityCard(701) != nil { exhibition["activity"] = ["id":701] as TrialRow }
            moment(115, after:106, by:10, .club, "周末看展，有一张照片想找作者",
                   "进门左边那张下雨的操场，放大看才发现跑道上有一只小猫。想问问是怎么等到的。",
                   photos:["eventgallery"], likes:19, extras:exhibition,
                   replies:[(2,"摄影社周末有人值班，带你去问。")])
            moment(114, after:105, by:3, .daily, "最后一球打了十七分钟",
                   "每次有人说投进就走，就全员突然不会投篮了。", photos:["eastcourt"], likes:51,
                   replies:[(11,"我路过两次，你们两次都在喊最后一个。"),(5,"下次换成投不进就走。")])
            moment(113, after:104, by:6, .club, "这周三不讲课，互相试一下对方做的东西",
                   "带能跑的版本过来就好。上周同学只点了两下就发现我忘记做返回按钮，笑了半天。",
                   photos:["coding"], likes:27, extras:["board":"college"],
                   replies:[(1,"我带上次那个课表，这回可以改周次了。")])
            moment(112, after:103, by:9, .daily, "今天没带耳机",
                   "走过琴房，听到有人把同一小节练了七遍。第八遍终于接上了，我在楼下也跟着松了口气。",
                   likes:76, replies:[(7,"那段和弦我也卡了一周。"),(8,"原来楼下还有听众。")])
            let covers: [Int64:String] = [701:"eventgallery",702:"eventresume",703:"eastcourt",704:"calico",
                                          705:"guitar",706:"note",707:"quietfloor",708:"coding"]
            var events = rows("trialEvents")
            for index in events.indices {
                guard events[index].localID("version") == 1, events[index]["coverUrl"] == nil,
                      let name = covers[events[index].localID()] else { continue }
                events[index]["coverUrl"] = "sample:" + name
            }
            state["trialEvents"] = events
            state["photoEdition2"] = true
        }
        if needsLetters {
            // Published examples live in the ordinary feed. Unclaimed submissions
            // stay in the review queue and cannot be returned by a mood filter.
            moment(122, after:102, by:7, .letter, "一起躲雨的十分钟",
                   "昨天在西门躲雨，你把耳机分了我一只。车来的时候歌还没放完。要是你看到这封信，能把歌名告诉我吗？",
                   likes:38, extras:["tags":[LetterStamp.topic, LetterStamp.meet.rawValue]],
                   replies:[(2,"好想知道那首歌，找到了也告诉我一声。")])
            moment(121, after:101, by:5, .letter, "其实北门那家豆花也很好吃",
                   "你问我为什么每周三都绕路去南门吃早饭。因为只有那天，我们的第一节课在同一栋楼。",
                   likes:87, extras:["tags":[LetterStamp.topic, LetterStamp.heart.rawValue]],
                   replies:[(3,"下周三记得多买一碗。")])
            moment(120, after:nil, by:10, .letter, "给明天第一次上台的室友",
                   "你的开场白我已经会背了。明天要是紧张就往第三排看，我们四个会坐在一起。",
                   likes:25, extras:["tags":[LetterStamp.topic, LetterStamp.wish.rawValue]],
                   replies:[(8,"有这样的室友真好。")])
            state["letterEdition1"] = true
        }
        state["posts"] = posts
        state["comments"] = comments
    }

    func publishLetter(title: String, text: String, owner: Int64, id: Int64) {
        var list = rows("posts")
        var row = list.first(where:{ $0.localID() == id }) ?? TrialRow()
        list.removeAll { $0.localID() == id }
        let entry = rows("trialLetters").first { $0.localID("targetId") == id }
        let tags = row["tags"] as? [String] ?? entry?["tags"] as? [String] ?? ["表白墙","心意"]
        row.merge(["title":title,"content":text,"id":id,"authorId":owner,"author":author(owner),"sourceType":"student",
                   "createdAt":row["createdAt"] ?? iso(),"publishedAt":iso(),"status":"published","board":"school",
                   "tags":tags,"lane":"LETTER"]) { _,new in new }
        state["posts"] = [row] + list
    }

    func trialPublish(_ body: TrialRow, actor: Int64, key: String? = nil) throws -> TrialRow {
        let profile = person(actor)
        let school = profile.localID("schoolId")
        if let destination = body["destination"] as? TrialRow {
            let scopeID = profile.localID((body["board"] as? String ?? "school") + "Id")
            guard school > 0, destination.localID("schoolId") == school, scopeID > 0,
                  scopeID == destination.localID("scopeId") else { throw deny("发布范围已变，请重新确认") }
        }
        let receipt = key.flatMap { $0.isEmpty ? nil : "postReceipt:\(actor):\($0)" }
        let bytes = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let stamp = String(bytes.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 })
        if let receipt, let prior = state[receipt] as? TrialRow {
            guard prior.localText("stamp") == stamp, prior.localID("schoolId") == school,
                  let row = visiblePost(prior.localID()), row.localID("authorId") == actor else {
                throw deny("这次投稿已经处理，请检查我的 PO")
            }
            return row
        }
        let id = nextID()
        _ = try recordPost(body,id:id,owner:actor,previous:nil)
        trialAdjustXP(actor,amount:12)
        if let receipt { state[receipt] = ["id":id, "stamp":stamp, "schoolId":school] as TrialRow }
        guard let post = visiblePost(id) else { throw deny("请刷新我的 PO 查看投稿") }
        return post
    }

    private func recordPost(_ body: TrialRow, id: Int64, owner: Int64, previous: TrialRow?) throws -> TrialRow {
        let tags = body["tags"] as? [String] ?? previous?["tags"] as? [String] ?? ["日常"]
        let lane = CampusLane.legacy(tags.first) ?? .daily
        if let dest = body["destination"] as? TrialRow, dest.localID("schoolId") != person(owner).localID("schoolId") {
            throw deny("学校已切换，请重新确认发布范围")
        }
        let anonymous = previous?.localFlag("anonymous") ?? body.localFlag("anonymous")
        guard !anonymous || (lane == .letter && tags.first == LetterStamp.topic &&
                (body["board"] as? String ?? "school") == "school" &&
                body["wall"] == nil && body["taskId"] == nil && body["activityId"] == nil &&
                body.localText("attachmentUrl").isEmpty) else { throw deny("匿名仅适用于校园来信") }
        var row: TrialRow = previous ?? ["id":id,"authorId":owner,"author":author(owner),"createdAt":iso(),"publishedAt":iso(),
                                        "board":"school","sourceType":"student","likeCount":0,"shareCount":0,"favoriteCount":0]
        for k in ["title","content","board","images","labels","guide","guideTitle","task"] {
            if let value = body[k] { row[k] = value }
        }
        if anonymous {
            let photos = row["images"] as? [String] ?? []
            guard Set(photos).count == photos.count, photos.count <= 9, photos.allSatisfy({ path in
                guard let key = MediaURL.localID(path),let photo = trFind("photos",key) else { return false }
                let bound = photo.localID("letterPost")
                return photo.localText("purpose") == "letter_photo" && photo.localID("owner") == owner
                    && (bound == 0 || bound == id) && path == "/api/media/\(key)/content"
            }) else { throw deny("请重新选择本人的来信图片") }
            for path in photos {
                if let key = MediaURL.localID(path) { change("photos",id:key) { $0["letterPost"] = id } }
            }
        } else if (row["images"] as? [String] ?? []).contains(where:{ path in
            guard let key = MediaURL.localID(path),let photo = trFind("photos",key) else { return false }
            return photo.localText("purpose") != "post" || photo.localID("owner") != owner
        }) {
            throw deny("请重新选择自己的公开配图")
        }
        row["anonymous"] = anonymous
        row["title"] = row.localText("title")
        row["content"] = row.localText("content")
        row["tags"] = tags
        row["lane"] = lane.rawValue
        if previous?.localText("lane") == "LETTER" && lane != .letter { withdrawLetter(id:id) }
        if previous != nil { row["editedAt"] = iso() }
        // An omitted attachmentUrl keeps the reference, including when its source
        // is temporarily hidden. Never save a viewer's preview as the reference.
        if let url = body["attachmentUrl"] as? String {
            guard url.isEmpty || currentAttachment(url, on:id) != nil else {
                throw deny("关联内容已不可见，请重新选择")
            }
            row["attachment"] = url.isEmpty ? nil : ["url":url] as TrialRow
        }
        if body["activityId"] != nil {
            let eventID = body.localID("activityId")
            guard currentActivityCard(eventID) != nil else { throw deny("活动已取消或不存在，请重新选择") }
            row["activity"] = ["id":eventID] as TrialRow
        } else {
            // Unlike attachmentUrl, a missing activityId on PUT removes this link.
            row["activity"] = nil
        }
        if var wall = body["wall"] as? TrialRow {
            wall["version"] = 1
            wall["state"] = "OPEN"
            wall["capacity"] = wall.localID("capacity")
            wall["joined"] = 0
            wall["waiting"] = 0
            row["wall"] = wall
        }
        if lane == .letter {
            row["status"] = "pending"
            queueLetter(id:id,body:row)
        } else { row["status"] = "published" }
        var list = rows("posts")
        if let i = list.firstIndex(where: { $0.localID() == id }) { list[i] = row }
        else { list.insert(row,at:0) }
        state["posts"] = list
        return presentPost(row)
    }

    func visiblePost(_ id: Int64) -> TrialRow? {
        guard let row = rows("posts").first(where:{ $0.localID() == id }), canSeePost(row) else { return nil }
        return presentPost(row)
    }

    func trialLetterPhotoAllowed(_ key:Int64,owner:Int64) -> Bool {
        guard let photo = trFind("photos",key), owner > 0, who > 0,
              photo.localText("purpose") == "letter_photo",photo.localID("owner") == owner,
              person(who).localID("schoolId") == 1, person(owner).localID("schoolId") == 1 else { return false }
        let id = photo.localID("letterPost")
        if id == 0 { return owner == who }
        guard let post = trFind("posts",id),post.localFlag("anonymous"),
              post.localID("authorId") == owner, !blocked(owner),
              (post["images"] as? [String])?.contains("/api/media/\(key)/content") == true else { return false }
        if post.localText("status") == "published" { return canSeePost(post) }
        guard post.localText("status") == "pending" else { return false }
        if owner == who { return true }
        return rows("trialLetters").contains { letter in
            guard letter.tdInt("targetId") == id,letter.tdInt("account") == owner else { return false }
            switch letter.tdText("state") {
            case "held":
                return tdCan("letter.review") && letter.tdInt("reviewer") == who &&
                    (letter.tdDate("holdUntil") ?? .distantPast) > Date()
            case "escalated":
                return rows("trialCases").contains { ticket in
                    ticket.tdInt("letterId") == letter.tdID && canReadEscalatedLetter(ticket,postID:id,owner:owner)
                }
            default: return false
            }
        }
    }

    private func canSeePost(_ item: TrialRow) -> Bool {
        let owner = item.localID("authorId")
        guard !blocked(owner) else { return false }
        if item.localText("status") != "published" { return owner == who && item.localText("status") == "pending" }
        guard ["major","college"].contains(item.localText("board")) else { return true }
        let key = item.localText("board") + "Id"
        return person(who).localID(key) == person(owner).localID(key)
    }

    private func currentActivityCard(_ id: Int64) -> TrialRow? {
        guard id > 0, let event = trialEventLink(id), event.localText("phase") != "CANCELLED" else { return nil }
        return ["id":id, "title":event.localText("title")]
    }

    func trialPostAuthor(_ account: Int64, post: Int64) -> TrialRow {
        if account != who, let item = trFind("posts",post), item.localFlag("anonymous"),
           item.localID("authorId") == account {
            return ["id":0, "uid":"00000000", "nickname":"匿名同学", "role":"USER", "level":0]
        }
        return author(account)
    }

    private func recommendable(_ row: TrialRow) -> Bool {
        guard let wall = row["wall"] as? TrialRow,
              ["FOUND","LOST"].contains(wall.localText("kind")) else { return true }
        return wall.localText("state") == "OPEN"
    }

    func currentAttachment(_ url: String, on host: Int64) -> TrialRow? {
        guard let uri = URL(string:url), let link = CampusLink(url:uri), link.attachmentURL == url else { return nil }
        if case .post(let id) = link {
            // Read only the target's own fields. Calling visiblePost recursively
            // would follow legacy A → A and A → B → A attachment chains forever.
            guard id != host, let item = trFind("posts",id), canSeePost(item),
                  item.localText("status") == "published" else { return nil }
            let title = item.localText("title"), text = item.localText("content")
            var card: TrialRow = ["url":url, "kind":"POST", "title":title.isEmpty ? String(text.prefix(48)) : title,
                                  "excerpt":String(text.prefix(112))]
            if let wall = item["wall"] as? TrialRow, ["FOUND","LOST"].contains(wall.localText("kind")) {
                card["wall"] = wall
                card["state"] = wall.localText("state")
                card["images"] = item["images"] as? [String] ?? []
                card["excerpt"] = text
                card["detail"] = "失物招领"
            }
            card["coverUrl"] = (item["images"] as? [String])?.first
            return card
        }
        let card = trialCard(url)
        return card.localText("kind") == "UNAVAILABLE" ? nil : card
    }

    func presentPost(_ original: TrialRow) -> TrialRow {
        var post = original
        let id = post.localID(), owner = post.localID("authorId")
        // Older campuses saved the full card selected by the author. Those
        // names, thumbnails and file titles do not grant the reader access.
        if let attachment = original["attachment"] as? TrialRow {
            post["attachment"] = currentAttachment(attachment.localText("url"), on:id)
        }
        if let event = original["activity"] as? TrialRow {
            post["activity"] = currentActivityCard(event.localID())
        }
        if original.localFlag("anonymous") && owner != who {
            post["author"] = trialPostAuthor(owner,post:id)
            post["authorId"] = 0
        } else { post["author"] = author(owner) }
        post["liked"] = flag("liked:\(id)")
        post["favorited"] = flag("saved:\(id)")
        post["commentCount"] = visibleComments(id).count
        return post
    }

    func stream(_ r: TrialRequest) throws -> Any? {
        if r.path.hasPrefix("wall") { return try wallAction(r) }
        if r.path.hasPrefix("posts/interaction-notices") { return reactions(r) }
        if ["posts","posts/letters/anonymous"].contains(r.path), r.method == "POST" {
            guard r.path != "posts/letters/anonymous" || r.body.localFlag("anonymous") else { throw deny("请确认匿名投稿") }
            return try trialPublish(r.body,actor:who,key:r.submissionKey)
        }
        if r.path == "posts/stream/seen" {
            var seen = state["seen:\(who)"] as? [String] ?? []
            for item in r.body["items"] as? [String] ?? [] where !seen.contains(item) { seen.append(item) }
            state["seen:\(who)"] = Array(seen.suffix(250))
            return true
        }
        guard let head = r.parts.first, head == "posts" || (head == "users" && ["posts","likes","post-favorites"].contains(r.parts.last ?? "")) else { return nil }
        if r.parts.count > 1, r.parts[1] == "comments" { return try commentAction(r) }
        if r.parts.count > 1, let id = Int64(r.parts[1]) {
            guard let original = trFind("posts",id), canSeePost(original) else { throw deny("这条 PO 已不可见") }
            let post = presentPost(original)
            let owner = original.localID("authorId")
            if r.parts.count == 2 {
                if r.method == "GET" { return post }
                guard owner == who else { throw deny("只能编辑自己的 PO") }
                if r.method == "DELETE" {
                    change("posts",id:id) { $0["status"] = "deleted" }
                    if post.localText("lane") == "LETTER" { withdrawLetter(id:id) }
                    return true
                }
                if r.method == "PUT" { return try recordPost(r.body,id:id,owner:who,previous:original) }
            }
            guard r.parts.count >= 3 else { throw deny("这条内容暂时不能修改") }
            switch r.parts[2] {
            case "like","favorite":
                let like = r.parts[2] == "like", key = like ? "liked:\(id)" : "saved:\(id)"
                let count = like ? "likeCount" : "favoriteCount", active = r.method == "POST"
                if active != flag(key) {
                    setFlag(key,active)
                    change("posts",id:id) { $0[count] = max(0,$0.localID(count) + (active ? 1 : -1)) }
                    if active && like { reaction(owner,"POST_LIKE",post:id) }
                }
                return active
            case "comments": return try discussion(id,post:post,r:r)
            case "share":
                let value = post.localID("shareCount") + 1
                change("posts",id:id) { $0["shareCount"] = value }
                return ["shareCount":value,"url":"unipo://post/\(id)"] as TrialRow
            default: return nil
            }
        }
        let posts = rows("posts").filter(canSeePost)
        let published = posts.filter { $0.localText("status") == "published" }
        if head == "users" {
            guard r.parts.count == 3 else { return nil }
            let owner = r.parts[1] == "me" ? who : (rows("people").first { $0.localText("uid") == r.parts[1] }?.localID() ?? 0)
            guard owner > 0, !blocked(owner) else { return [TrialRow]() }
            if let action = r.parts.last, action == "likes" || action == "post-favorites" {
                let key = action == "likes" ? "liked:" : "saved:"
                return published.filter { row in
                    (who == owner || !row.localFlag("anonymous")) && flag(key + String(row.localID()),owner:owner)
                }.map(presentPost)
            }
            return posts.filter { $0.localID("authorId") == owner && (owner == who || !$0.localFlag("anonymous")) }.map(presentPost)
        }
        switch r.path {
        case "posts/stream":
            let seen = Set(state["seen:\(who)"] as? [String] ?? [])
            var list = published.filter(recommendable).map { row -> TrialRow in ["id":"P:\(row.localID())","post":presentPost(row)] }
            list.insert(contentsOf:communityStream(),at:min(4,list.count))
            let ordered = list.filter { !seen.contains($0.localText("id")) } + list.filter { seen.contains($0.localText("id")) }
            return page(ordered,r)
        case "posts/letters":
            let mine = r.query["mode"]?.lowercased() == "mine"
            let results = (mine ? posts : published).filter { row in
                row.localText("lane") == "LETTER" && (!mine || row.localID("authorId") == who)
                && (r.query["mode"]?.lowercased() != "saved" || flag("saved:\(row.localID())"))
                && (r.query["mood"] == nil || (row["tags"] as? [String] ?? []).contains(r.query["mood"] ?? ""))
            }
            return page(results.map(presentPost),r)
        case "posts/tag/summary":
            let tag = r.query["name"] ?? ""
            return ["name":tag,"tasks":[],"postCount":published.filter { ($0["tags"] as? [String] ?? []).contains(tag) }.count] as TrialRow
        case "posts/site","posts/page","posts/tag","posts/linked","posts/following":
            let channel = r.query["channel"] ?? r.query["tab"]?.uppercased() ?? "ALL"
            let matches = published.filter { row in
                if r.path == "posts/following" { return follows(who,row.localID("authorId")) && row.localText("lane") != "LETTER" }
                if r.path == "posts/linked" {
                    let section = r.query["activityId"] != nil ? "activity" : "task"
                    guard let target = Int64(r.query[section+"Id"] ?? ""), target > 0 else { return false }
                    if section == "activity", currentActivityCard(target) == nil { return false }
                    return (row[section] as? TrialRow)?.localID() == target
                }
                if r.path == "posts/tag" { return (row["tags"] as? [String] ?? []).contains(r.query["name"] ?? "") }
                switch channel {
                case "ALL","SCHOOL": return row.localText("lane") != "LETTER"
                case "RECOMMEND": return recommendable(row)
                case "FOLLOWING": return !row.localFlag("anonymous") && follows(who,row.localID("authorId"))
                case "COLLEGE","MAJOR": return row.localText("board").uppercased() == channel
                case "SEARCH": return (row.localText("title") + " " + row.localText("content")).localizedCaseInsensitiveContains(r.query["q"] ?? "")
                default: return row.localText("lane") == channel
                }
            }
            if r.path == "posts/linked" {
                return Array(matches.prefix(max(1,min(50,Int(r.query["limit"] ?? "20") ?? 20)))).map(presentPost)
            }
            return page(matches.map(presentPost),r)
        case "posts/card": return trialCard(r.query["url"] ?? "")
        case "posts/cards/preview": return ["items":(r.body["urls"] as? [String] ?? []).map(trialCard)]
        default: return nil
        }
    }
}
