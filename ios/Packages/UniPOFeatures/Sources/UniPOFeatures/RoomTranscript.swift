import SwiftUI
import UniPOCore
import UniPOUI

private struct RoomEnd: PreferenceKey {
    static var defaultValue: RoomViewport { RoomViewport(end: .infinity, height: 0) }
    static func reduce(value: inout RoomViewport, nextValue: () -> RoomViewport) {
        let next = nextValue()
        if next.height > 0, next.end.isFinite { value = next }
    }
}

/// On iOS 18+ the actual end marker determines visibility. The scroll
/// geometry is only a tolerance for showing the jump button, never a receipt.
private struct RoomScrollTracking: ViewModifier {
    @Binding var atEnd: Bool
    @Binding var nearby: Bool
    @Binding var moving: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    let visible = geometry.visibleRect
                    let height = geometry.contentSize.height
                    guard visible.height > 0, height > visible.height else { return true }
                    return RoomViewport(end: height - visible.minY, height: visible.height).following
                } action: { _, close in nearby = close }
                .onScrollPhaseChange { _, phase in moving = phase != .idle }
        } else {
            content.onPreferenceChange(RoomEnd.self) { viewport in
                atEnd = viewport.atEnd
                nearby = viewport.height <= 0 || viewport.following
            }
        }
    }
}

/// Group chat separates runs at seven minutes or a campus day boundary.
/// Direct messages have their own threshold.
private struct RoomSequence {
    let showTime: Bool
    let showAuthor: Bool

    init(previous:RoomLine?, line:RoomLine, unread:Bool) {
        guard let previous, let prior = ActivityTime.parse(previous.sentAt),
              let current = ActivityTime.parse(line.sentAt) else {
            showTime = ActivityTime.parse(line.sentAt) != nil
            showAuthor = true
            return
        }
        let gap = current.timeIntervalSince(prior)
        let time = gap < 0 || gap >= 420 || !ActivityTime.calendar.isDate(prior,inSameDayAs:current)
        showTime = time
        showAuthor = time || unread || previous.withdrawn || previous.author.id != line.author.id ||
            previous.author.uid != line.author.uid || previous.author.role != line.author.role || previous.mine != line.mine
    }
}

struct RoomTranscript: View {
    let timeline: GroupTimeline
    let foreground: Bool
    let goToTail: Int
    @Binding var target: ReplyAnchor?
    let handle: (RoomIntent) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var atEnd = false
    @State private var nearby = true
    @State private var moving = false
    @State private var fetchingHistory = false
    @State private var unseen = false
    @State private var firstUnread: Int64?
    @State private var marker: Int64?
    @State private var mention = false
    @State private var ignored: Int64?
    @Namespace private var space
    private var readingTail: Bool { foreground && atEnd && !moving && !fetchingHistory && target == nil }
    private var receipt: String {
        "\(timeline.id):\(timeline.seatEpoch):\(readingTail):\(timeline.rows.first?.id ?? 0):\(timeline.detail?.room.unread ?? 0)"
    }

    @ViewBuilder private var tail: some View {
        let marker = Color.clear.frame(height: 3)
        if #available(iOS 18.0, *) {
            marker.onScrollVisibilityChange(threshold: 0.6) { visible in atEnd = visible }
        } else {
            marker
        }
    }

    @ViewBuilder private func legacyBounds(_ height: CGFloat) -> some View {
        if #available(iOS 18.0, *) {
            EmptyView()
        } else {
            GeometryReader { area in
                Color.clear.preference(key: RoomEnd.self, value: RoomViewport(
                    end: area.frame(in: .named(space)).maxY, height: height))
            }
        }
    }

    var body: some View {
        let ordered = Array(timeline.rows.reversed())
        return GeometryReader { bounds in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:6) {
                        if timeline.cursor != nil {
                            Button("更早的消息") {
                                let anchor = ordered.first?.id
                                let seat = timeline.seatEpoch
                                fetchingHistory = true
                                Task {
                                    defer { fetchingHistory = false }
                                    await timeline.load(more:true)
                                    guard !Task.isCancelled, seat == timeline.seatEpoch,
                                          let anchor, timeline.rows.contains(where: { $0.id == anchor }) else { return }
                                    reader.scrollTo(anchor,anchor:.top)
                                }
                            }.disabled(timeline.loading).font(.footnote).frame(minHeight:44)
                        } else if !timeline.loading {
                            Label("仅展示你加入后的消息",systemImage:"lock")
                                .font(.caption).foregroundStyle(UniColor.tertiary).padding(.vertical,9)
                        }
                        if timeline.loading && (ordered.isEmpty || fetchingHistory) { UniBusy() }
                        if !timeline.loading && ordered.isEmpty && timeline.issue == nil {
                            Text("和大家打个招呼吧").foregroundStyle(.secondary).font(.callout)
                                .padding(.vertical,42)
                        }
                        ForEach(Array(ordered.enumerated()),id:\.element.id) { index,line in
                            row(line,previous:index > 0 ? ordered[index-1] : nil)
                                .quotedHighlight(target?.id == line.id).id(line.id)
                        }
                        tail.id("room-end")
                    }
                    .padding(.horizontal,13).padding(.top,9)
                    .background { legacyBounds(bounds.size.height) }
                }
                .coordinateSpace(name:space)
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await timeline.load() }
                .modifier(RoomScrollTracking(atEnd: $atEnd, nearby: $nearby, moving: $moving))
                .onChange(of: readingTail) { _, visible in if visible { unseen = false } }
                .onChange(of:timeline.rows.first?.id) { old,current in
                    // The first page uses the default bottom anchor. An already
                    // populated transcript may receive its first event mid-scroll.
                    guard let old, let current, current > old else { return }
                    if readingTail { jump(reader) }
                    else { unseen = true }
                }
                .onChange(of:timeline.detail?.unreadStart,initial:true) { _,next in
                    guard let next, let detail = timeline.detail else { return }
                    if firstUnread == nil || !atEnd {
                        if detail.room.unread > 1 { firstUnread = next }
                        mention = detail.mentionTarget != nil
                        if !atEnd || detail.room.unread > 4 {
                            marker = detail.mentionTarget ?? (detail.room.unread > 4 ? next : nil)
                        }
                    }
                }
                .overlay(alignment:.topTrailing) {
                    if let marker, marker != ignored, marker != timeline.rows.first?.id {
                        HStack(spacing:3) {
                            Button { handle(.view(marker)); ignored = marker } label: {
                                Label(mention ? "有人提到你" : "定位未读",systemImage:mention ? "at" : "scope")
                                    .font(.subheadline.weight(.medium)).padding(.leading,12).frame(minHeight:44)
                            }
                            Button { ignored = marker } label: {
                                UniBarGlyph(.close, size: 17).frame(width:44,height:44).contentShape(Rectangle())
                            }.accessibilityLabel("忽略定位")
                        }.softActionSurface(radius:17).padding(12)
                    }
                }
                .onChange(of:goToTail) { _,_ in jump(reader) }
                .modifier(ChatJump(target: $target, reader: reader, active: foreground) { request in
                    guard timeline.id == request.conversation else { return .interrupted }
                    return await timeline.locate(message: request.id)
                })
                .overlay(alignment:.bottomTrailing) {
                    if !atEnd && (!nearby || unseen) && !ordered.isEmpty {
                        Button { jump(reader) } label: {
                            LatestMessageLabel(count: unseen ? 1 : 0, title: unseen ? "有新消息" : "",
                                               latest: ordered.last?.id, live: foreground && ordered.last?.mine == false)
                                .font(.subheadline.bold()).padding(.horizontal,14).frame(minWidth:44,minHeight:44)
                                .softActionSurface(radius:17)
                        }
                        .buttonStyle(TactileButton(scale: 0.96))
                        .accessibilityLabel("回到最新消息")
                        .accessibilityValue(unseen ? "有新消息" : "").padding(12)
                    }
                }
                .task(id:receipt) {
                    guard readingTail, let id = timeline.rows.first?.id else { return }
                    let seat = timeline.seatEpoch
                    for delay in [420, 1600, 5200, 15000] {
                        do { try await Task.sleep(for:.milliseconds(delay)) } catch { return }
                        guard !Task.isCancelled, readingTail, seat == timeline.seatEpoch,
                              timeline.awaitingRead(id) else { return }
                        if await timeline.read(visible:id,foreground:foreground) {
                            campusRoomChanged()
                            return
                        }
                    }
                }
            }
        }
    }

    private func row(_ line:RoomLine, previous:RoomLine?) -> some View {
        let run = RoomSequence(previous:previous,line:line,unread:firstUnread == line.id)
        return VStack(spacing:8) {
            if firstUnread == line.id {
                HStack(spacing:10) {
                    Rectangle().fill(UniColor.tertiary.opacity(0.19)).frame(height:0.5)
                    Text("以下为新消息").font(.caption).foregroundStyle(UniColor.tertiary).fixedSize()
                    Rectangle().fill(UniColor.tertiary.opacity(0.19)).frame(height:0.5)
                }
            }
            if run.showTime {
                Text(MessageTimeline.label(line.sentAt)).font(.caption2).foregroundStyle(UniColor.tertiary)
                    .monospacedDigit().padding(.top,previous == nil ? 0 : 4)
            }
            if let detail = timeline.detail {
                RoomBubble(line:line,detail:detail,handle:handle,showAuthor:run.showAuthor)
            }
        }.padding(.top,run.showAuthor ? 6 : 0)
    }

    private func jump(_ reader: ScrollViewProxy) {
        target = nil
        withAnimation(reduced ? nil : UniMotion.change) {
            reader.scrollTo("room-end",anchor:.bottom)
        }
    }
}

/// Only the current room seat can confer a crown or shield. A campus credential is separate.
struct RoomAuthorName: View {
    let author: RoomPerson
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment:.leading,spacing:3)) :
            AnyLayout(HStackLayout(spacing:5))
        layout {
            Text(author.name).font(.caption.weight(.medium)).foregroundStyle(UniColor.secondary)
                .lineLimit(size.isAccessibilitySize ? nil : 1)
            if author.role.active && StudentPlate.visibleUID(author.uid) {
                HStack(spacing:4) {
                    if let card = author.card {
                        StudentMarks(uid:author.uid,direct:card,level:true)
                    }
                    if author.role.staff {
                        let owner = author.role == .owner
                        let metal = Color(hex:scheme == .dark ? 0xDCBC8E : 0x91652E)
                        Image(systemName:owner ? "crown.fill" : "checkmark.shield.fill")
                            .font(.system(size:12,weight:.medium))
                            .foregroundStyle(owner ? metal : UniColor.link)
                            .accessibilityLabel(author.role.label)
                    }
                }.fixedSize(horizontal:true,vertical:false).layoutPriority(1)
            }
        }.accessibilityElement(children:.combine)
            .campusMarkProbe("room.author.\(author.uid)")
    }
}

struct RoomBubble: View {
    @State private var copied: SocialCopy?
    let line: RoomLine
    let detail: RoomDetail
    let handle: (RoomIntent) -> Void
    var showAuthor = true
    @State private var report: ReportTarget?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size
    private var author: RoomPerson { line.author }
    private var remind: (() -> Void)? {
        guard !line.mine, detail.canSend, author.role.active,
              author.id != detail.me?.id, RoomMentionText(author) != nil else { return nil }
        return { handle(.mention(author)) }
    }

    var body: some View {
        if line.withdrawn {
            Text((line.mine ? "你" : author.name) + "的消息已撤回")
                .font(.footnote).foregroundStyle(UniColor.tertiary).padding(.vertical,6)
        } else {
            HStack(alignment:.top,spacing:9) {
                if line.mine {
                    CopyMargin(minimum: size.isAccessibilitySize ? 8 : 50, mine: true, item: line.id,
                               receipt: $copied)
                }
                else {
                    UserProfileLink(uid:author.uid,name:author.nickname,chat:.group(line.groupId),mention:remind) {
                        UniAvatar(url:author.avatarUrl,name:author.nickname,size:36,shape:.circle)
                            .frame(width:44,height:44)
                    }.disabled(!StudentPlate.visibleUID(author.uid)).accessibilityLabel(author.nickname + "的主页")
                        .accessibilityIdentifier("group.peer.\(line.id)")
                }
                VStack(alignment:line.mine ? .trailing : .leading,spacing:4) {
                    if !line.mine && showAuthor { RoomAuthorName(author:author) }
                    RoomLineContent(line:line,handle:handle)
                        .uniContextMenu { actions }
                    if !line.reactions.isEmpty { stamps }
                }
                if !line.mine {
                    CopyMargin(minimum: size.isAccessibilitySize ? 0 : 19, mine: false, item: line.id,
                               receipt: $copied)
                } else {
                    UniAvatar(url:author.avatarUrl,name:author.nickname,size:36,shape:.circle)
                        .frame(width:44,height:44).accessibilityHidden(true)
                }
            }
            .modifier(ChatReplyGesture(enabled:detail.canSend) { handle(.reply(line)) })
            .coversChat(report != nil)
            .fullScreenCover(item:$report) { ReportSheet(target:$0) }
        }
    }

    private var stamps: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:5) { reactions }
            ScrollView(.horizontal,showsIndicators:false) { HStack(spacing:5) { reactions } }
        }
    }
    private var reactions: some View {
        ForEach(line.reactions) { stamp in
            Button { handle(.react(line,stamp.emoji)) } label: {
                HStack(spacing:4) {
                    Text(RoomEmoji.glyph(stamp.emoji)).font(.footnote)
                    Text("\(stamp.count)").font(.caption.weight(.semibold)).monospacedDigit()
                        .contentTransition(reduced ? .identity : .numericText(value: Double(stamp.count)))
                }
                .foregroundStyle(stamp.mine ? UniColor.link : UniColor.secondary)
                .padding(.horizontal,9).padding(.vertical,5)
                .background(stamp.mine ? UniColor.link.opacity(0.09) : UniColor.surface,in:Capsule())
                .overlay(Capsule().strokeBorder(stamp.mine ? UniColor.link.opacity(0.42) : UniColor.ink.opacity(0.08),lineWidth:0.7))
                .frame(minWidth:40,minHeight:34).contentShape(Rectangle())
            }.buttonStyle(TactileButton(scale:0.97)).disabled(!detail.canSend)
                .accessibilityLabel((stamp.mine ? "取消回应 " : "回应 ") + RoomEmoji.glyph(stamp.emoji))
                .accessibilityValue("\(stamp.count) 人回应")
                .accessibilityAddTraits(stamp.mine ? .isSelected : [])
                .animation(reduced ? nil : UniMotion.feedback,value:stamp.mine)
                .animation(reduced ? nil : UniMotion.change,value:stamp.count)
        }
    }

    @ViewBuilder private var actions: some View {
        if detail.canSend {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 2) {
                ForEach(RoomEmoji.choices,id:\.self) { item in
                    Button(RoomEmoji.glyph(item)) { handle(.react(line,item)) }
                }
            }
            .controlSize(.small)
            .padding(.bottom, 4)
            Button("引用",systemImage:"arrowshape.turn.up.left") { handle(.reply(line)) }
            if !line.mine && author.role.active {
                Button("提醒 " + author.name,systemImage:"at") { handle(.mention(author)) }
            }
        }
        Button("查看上下文",systemImage:"scope") { handle(.context(line.id)) }
        if !line.content.isEmpty {
            Button("复制文字",systemImage:"doc.on.doc") {
                copied = SocialCopy.write(line.content, item: line.id)
            }
        }
        if !line.mine, author.role.active {
            Button("私信",systemImage:"bubble.left") { handle(.direct(author)) }
        }
        if detail.canManage {
            Button(detail.pinned?.id == line.id ? "取消置顶" : "置顶消息",systemImage:"pin") { handle(.pin(line)) }
        }
        if line.canRecall || line.canRemove {
            Button(line.mine ? "撤回" : "移除",systemImage:"trash",role:.destructive) { handle(.remove(line)) }
        }
        if !line.mine {
            if author.role == .owner {
                Button("向平台举报群主",systemImage:"flag",role:.destructive) {
                    report = .user(uid:author.uid,name:author.nickname)
                }
            } else {
                Button("举报群消息",systemImage:"flag",role:.destructive) { handle(.report(line)) }
            }
        }
    }
}

struct RoomLineContent: View {
    let line: RoomLine
    let handle: (RoomIntent) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment:line.mine ? .trailing : .leading,spacing:4) {
            if let quote = line.visibleReply {
                Button { handle(.view(quote.id)) } label: {
                    quoted(quote.author + " · " + quote.summary)
                }
                .buttonStyle(TactileButton(scale:0.98))
                .accessibilityHint("查看引用的上下文")
                .accessibilityIdentifier("group.reply.\(line.id)")
            } else if line.replyMissing {
                quoted("引用的消息已不可见")
            }
            if line.attachment {
                Button { handle(.attachment(line)) } label: {
                    if line.kind == "IMAGE" { RoomPhoto(line:line) }
                    else { RoomDocumentCard(line:line) }
                }.buttonStyle(TactileButton(scale:0.985))
                    .accessibilityIdentifier("group.file.\(line.id)")
            }
            if line.kind == "POLL", let poll = line.poll {
                Button { handle(.poll(line.id)) } label: {
                    RoomPollTile(title:line.content,poll:poll)
                }.buttonStyle(TactileButton(scale:0.985))
            } else if let card = CampusCard(message:line.content,space:CardEnvironment.space) {
                CampusMessageCard(card:card,route:Binding(get:{ nil },set:{ if let target = $0 { handle(.card(target)) } }))
            } else if !line.content.isEmpty || line.mentionName != nil {
                bubble
            }
        }
    }

    private func quoted(_ text:String) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:6) {
            Image(systemName:"arrowshape.turn.up.left").font(.caption2.weight(.medium)).accessibilityHidden(true)
            Text(verbatim:text).font(.caption).lineSpacing(2).lineLimit(size.isAccessibilitySize ? nil : 2)
                .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
        }
        .foregroundStyle(UniColor.secondary)
        .padding(.horizontal,10).padding(.vertical,7)
        .background(UniColor.secondary.opacity(0.075),in:RoundedRectangle(cornerRadius:10,style:.continuous))
        .contentShape(Rectangle())
    }

    private var message: AttributedString {
        var text = AttributedString("")
        if let name = line.mentionName, !name.isEmpty {
            var at = AttributedString("@" + name + " ")
            at.font = Font.body.weight(.semibold)
            at.foregroundColor = UniColor.shareCount
            if line.mentionsMe && !line.mine { at.backgroundColor = UniColor.shareCount.opacity(0.09) }
            text.append(at)
        }
        text.append(AttributedString(line.content))
        return text
    }

    private var bubble: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius:line.mine ? 18 : 6,
            bottomLeadingRadius:18,bottomTrailingRadius:18,topTrailingRadius:line.mine ? 6 : 18,style:.continuous)
        return Text(message).font(.body).lineSpacing(2)
            .accessibilityIdentifier("group.text.\(line.id)")
            .foregroundStyle(line.mine ? UniColor.sentInk : UniColor.ink)
            .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
            .padding(.horizontal,14).padding(.vertical,10)
            .background(line.mine ? UniColor.sentBubble : UniColor.surface,in:shape)
            .overlay(shape.strokeBorder(UniColor.ink.opacity(line.mine ? 0 : 0.035),lineWidth:0.6))
    }
}
