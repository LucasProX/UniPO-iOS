import SwiftUI
import UniPOCore
import UniPOUI

struct ChannelTopicRow: View {
    @State private var copied: SocialCopy?
    let topic: ChannelTopic
    let group: CampusCircle?
    var compact = true
    var streamName: String? = nil
    var openGroup: (() -> Void)? = nil
    var repliesAllowed = true
    let open: () -> Void
    let update: (ChannelTopic) -> Void
    let deleted: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var report = false
    @State private var remove = false
    @State private var issue: String?
    @State private var conversation: ConversationView?
    @State private var busy = false
    @State private var gallery = false
    @State private var share = false
    @State private var index = 0
    private var accent: Color { UniColor.link }
    private var pictures: [CommunityPhoto] { topic.photos ?? [] }
    private var isRoot: Bool { topic.parentId == nil }
    private var canWrite: Bool { isRoot && auth.profile?.id != topic.author.id }

    var body: some View {
        VStack(alignment: .leading, spacing: streamName == nil ? 9 : 6) {
            header
            if !isRoot {
                if let person = topic.replyTo, topic.replyToId != topic.rootReplyId {
                    Text("回复 @" + person.nickname)
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(2)
                } else if topic.rootReplyId != nil && topic.replyToId == nil {
                    Text("原回复不可见").font(.caption).foregroundStyle(.secondary)
                }
            }
            if compact {
                Button(action: open) { wording.contentShape(Rectangle()) }
                    .buttonStyle(TactileButton(scale: 0.991))
                    .accessibilityIdentifier("circle.topic.\(topic.id)")
            } else { wording.textSelection(.enabled) }
            AuthorSignature(labels: topic.labels ?? [], compact: compact)
            if !pictures.isEmpty { grid }
            if let file = topic.file {
                ChannelFileLink(file: file, small: true).padding(12)
                    .uniInsetCard(CampusDocumentFormat(suffix: file.fileExtension).tone, radius: 19)
            }
            if streamName != nil && isRoot { streamReactions }
            else { reactions }
        }
        .padding(.horizontal,streamName == nil ? 17 : 14)
        .padding(.top,isRoot ? 10 : 8).padding(.bottom,streamName == nil ? 7 : 1)
        .fullScreenCover(isPresented: $share) {
            CampusCardShare(link: .discussion(topic.circleId, topic.id), title: topic.title, detail: group?.name ?? streamName ?? "兴趣圈")
        }
        .fullScreenCover(isPresented: $report) { FlagForm(kind: .topic, id: topic.id).environment(auth) }
        .fullScreenCover(item: $conversation) { MessagesView(initialConversation: $0).environment(auth) }
        .fullScreenCover(isPresented: $gallery) { CampusGallery(pictures: pictures, index: index).environment(auth) }
        .uniConfirmationDialog(isRoot ? "删除话题后，相关回复也将无法访问。" : "删除回复后无法恢复。",
                            isPresented: $remove, titleVisibility: .visible) {
            Button("确认删除", role: .destructive) { Task { await erase() } }
            Button("取消", role: .cancel) {}
        }.channelAlert($issue)
    }

    private var stackOrigin: Bool {
        typeSize >= .xxLarge || (streamName ?? topic.sectionName ?? "").count > 7
    }
    @ViewBuilder private var origin: some View {
        if let streamName, let openGroup {
            Button(action: openGroup) {
                HStack(spacing:5) {
                    Image(systemName:"person.2.circle.fill")
                    Text(streamName).lineLimit(typeSize.isAccessibilitySize ? nil : stackOrigin ? 2 : 1)
                        .multilineTextAlignment(.leading)
                    Image(systemName:"chevron.forward").font(.caption2.weight(.semibold))
                }
                .font(.caption.weight(.medium)).foregroundStyle(accent)
                .padding(.horizontal,8).padding(.vertical,5)
                .background(accent.opacity(0.10),in:RoundedRectangle(cornerRadius:9,style:.continuous))
                .frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(TactileButton()).accessibilityLabel("兴趣圈 " + streamName)
                .accessibilityHint("查看圈子和共享文件")
        } else if isRoot, let name = topic.sectionName {
            Label(name, systemImage: "number").font(.caption.weight(.medium)).foregroundStyle(accent)
                .accessibilityLabel("频道 · " + name)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
    }

    private var authorIdentity: some View {
        let person = topic.author
        let visible = StudentPlate.visibleUID(person.uid)
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 5))
        return HStack(spacing: 9) {
            if !typeSize.isAccessibilitySize {
                UserProfileLink(uid: person.uid, name: person.nickname) {
                    UniAvatar(url: person.avatarUrl, name: person.nickname, size: isRoot ? 35 : 30, shape: .circle)
                }.disabled(!visible).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                layout {
                    UserProfileLink(uid: person.uid, name: person.nickname) {
                        Text(person.nickname).uniFont(15, weight: .semibold).foregroundStyle(UniColor.ink)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }.disabled(!visible)
                    // Home supplies the same batch as ordinary posts. Keep these
                    // outside the profile button so its label cannot hide the marks.
                    if streamName != nil, visible {
                        StudentMarks(uid: person.uid, level: true).layoutPriority(1)
                    } else if isRoot, visible, group?.joined == true {
                        StudentMarks(uid: person.uid, level: true, inlineRole: true)
                    }
                }
                if isRoot {
                    Text(RelativeTime.text(from: topic.createdAt)).font(.caption)
                        .foregroundStyle(UniColor.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
            }.multilineTextAlignment(.leading)
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder private var identityAndOrigin: some View {
        if !stackOrigin, streamName != nil, openGroup != nil {
            // A short circle name can still collide with a long author name or
            // several marks on a narrow phone. Measure them together first.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) {
                    authorIdentity
                    Spacer(minLength: 1)
                    origin
                }
                VStack(alignment: .leading, spacing: 0) {
                    authorIdentity
                    origin
                }
            }
        } else {
            HStack(spacing: 9) {
                authorIdentity
                Spacer(minLength: 1)
                if !stackOrigin, isRoot, topic.sectionName != nil {
                    origin.frame(maxWidth: 126, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder private var header: some View {
        HStack(alignment: .top, spacing: 9) {
            identityAndOrigin.frame(maxWidth: .infinity, alignment: .leading)
            UniMenu {
                if isRoot {
                    UniMenuOption("分享话题", systemImage: "square.and.arrow.up") { share = true }
                    if group?.manages == true || topic.canManage == true {
                        UniMenuOption(topic.pinned ? "取消置顶" : "置顶话题", systemImage: "pin") {
                            toggle(.pin, on: topic.pinned)
                        }
                        UniMenuOption(topic.repliesLocked == true ? "开放回复" : "停止回复", systemImage: "lock") {
                            toggle(.lock, on: topic.repliesLocked == true)
                        }
                    }
                }
                UniMenuOption("复制文字", systemImage: "doc.on.doc") {
                    copied = SocialCopy.write(topic.content, item: topic.id)
                }
                if topic.author.id != auth.profile?.id {
                    UniMenuOption("举报", systemImage: "flag") { report = true }
                }
                if topic.canDelete {
                    UniMenuOption("删除", systemImage: "trash", role: .destructive) { remove = true }
                }
            } label: {
                UniBarGlyph(.more, size: 20).foregroundStyle(UniColor.secondary)
                    .copyCompletion($copied, item: topic.id)
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.accessibilityLabel("发言选项")
        }
        if stackOrigin { origin }
    }

    private var wording: some View {
        let body = compact ? CampusPreview.body(topic.content) : topic.content
        return VStack(alignment: .leading, spacing: 6) {
            if isRoot {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if topic.pinned {
                        Text("置顶").font(.caption.weight(.semibold)).foregroundStyle(accent)
                            .padding(.horizontal, 5).padding(.vertical, 3)
                            .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 6)).fixedSize()
                    }
                    Text(topic.title).font(compact ? .headline : .title2.weight(.bold))
                        .lineLimit(compact && !typeSize.isAccessibilitySize ? 2 : nil)
                }
            }
            if !compact || (!body.isEmpty && body != topic.title) {
                Text(verbatim:body).font(.body).foregroundStyle(compact ? UniColor.inkSoft : UniColor.ink)
                    .lineLimit(compact ? (typeSize.isAccessibilitySize ? 5 : 3) : nil).lineSpacing(3)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
    }

    private var grid: some View {
        let count = pictures.count
        let columns = count == 1 ? 1 : (count == 2 || (count == 4 && !compact) ? 2 : 3)
        let shown = compact ? min(count, columns) : count
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: columns), spacing: 5) {
            ForEach(0..<shown, id: \.self) { n in
                Button { index = n; gallery = true } label: {
                    Color.clear.aspectRatio(count == 1 ? (compact ? 1.85 : 1.35) : 1, contentMode: .fit)
                        .overlay {
                            CampusPhotoView(id: pictures[n].id, pixels: count == 1 ? 1080 : 360)
                            if n == shown - 1 && count > shown {
                                Color.black.opacity(0.36)
                                Text("+\(count - shown)").foregroundStyle(.white).font(.headline)
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 11))
                }.buttonStyle(TactileButton(scale: 0.988)).accessibilityLabel("图片 \(n + 1)，共 \(count) 张")
            }
        }
    }

    private func like() {
        communityTap(topic.heartMark,value:topic.heartValue,auth:auth,issue:{ issue = $0 }) { on in
            let result = try await APIClient.shared.setTopic(topic,.like,enabled:on)
            return result.heartValue
        }
    }

    private func saveTopic() {
        communityTap(topic.saveMark,value:topic.saveValue,auth:auth,issue:{ issue = $0 }) { on in
            let result = try await APIClient.shared.setTopic(topic,.favorite,enabled:on)
            return result.saveValue
        }
    }

    private var streamReactions: some View {
        let marks = CommunityMarks.shared
        let heart = marks.visible(topic.heartMark,value:topic.heartValue,revision:auth.authenticationRevision)
        let star = marks.visible(topic.saveMark,value:topic.saveValue,revision:auth.authenticationRevision)
        return HStack(spacing:0) {
            StreamMetric(symbol:topic.repliesLocked == true ? "lock" : "bubble.right",title:"回复",
                         count:topic.replies,action:open)
                .disabled(topic.repliesLocked == true && !compact)
            if canWrite {
                StreamMetric(symbol:"paperplane",title:"私信作者") { Task { await contact() } }.disabled(busy)
            } else {
                Color.clear.frame(minWidth:44,maxWidth:.infinity,minHeight:44,maxHeight:44)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
            StreamMetric(symbol:star.on ? "bookmark.fill" : "bookmark",title:star.on ? "取消收藏话题" : "收藏话题",
                         count:star.count,tint:star.on ? UniColor.link : UniColor.secondary,action:saveTopic)
            StreamMetric(symbol:heart.on ? "heart.fill" : "heart",title:heart.on ? "取消点赞" : "点赞",
                         count:heart.count,tint:heart.on ? UniColor.link : UniColor.secondary,action:like)
        }
    }

    private var reactions: some View {
        let marks = CommunityMarks.shared
        let heart = marks.visible(topic.heartMark,value:topic.heartValue,revision:auth.authenticationRevision)
        let star = marks.visible(topic.saveMark,value:topic.saveValue,revision:auth.authenticationRevision)
        return HStack(spacing: typeSize.isAccessibilitySize ? 5 : 12) {
            if isRoot {
                Button(action: open) {
                    ViewThatFits(in:.horizontal) {
                        Label("\(topic.replies) 条回复",systemImage:topic.repliesLocked == true ? "lock" : "bubble.right")
                            .fixedSize()
                        Image(systemName:topic.repliesLocked == true ? "lock" : "bubble.right")
                    }.frame(minWidth:44,minHeight:44)
                }.disabled(topic.repliesLocked == true && !compact).accessibilityLabel("\(topic.replies) 条回复")
            } else {
                Text(RelativeTime.text(from: topic.createdAt)).lineLimit(1).foregroundStyle(.secondary).font(.caption)
                if repliesAllowed {
                    Button("回复", action: open).frame(minHeight: 40)
                }
            }
            ReactionButton(selected: heart.on, action: like) { pulse in
                HStack(spacing:4) {
                    ReactionMark(symbol: heart.on ? "heart.fill" : "heart", size: 16, pulse: pulse)
                    if !typeSize.isAccessibilitySize {
                        MetricDigits(count: heart.count, fallback: "赞")
                    }
                }.foregroundStyle(heart.on ? UniColor.link : UniColor.secondary)
                    .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityLabel(heart.on ? "取消赞" : "点赞")
                .accessibilityValue(String(heart.count))
            if isRoot {
                ReactionButton(selected: star.on, action: saveTopic) { pulse in
                    ReactionMark(symbol: star.on ? "bookmark.fill" : "bookmark", size: 16, pulse: pulse)
                        .foregroundStyle(star.on ? UniColor.link : UniColor.secondary)
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel(star.on ? "取消收藏话题" : "收藏话题")
                    .accessibilityIdentifier("circle.topic.save.\(topic.id)")
            }
            Spacer(minLength: 1)
            if canWrite {
                Button { Task { await contact() } } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("私信作者", systemImage: "paperplane").fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "paperplane")
                    }.frame(minWidth: 44, minHeight: 44)
                }.disabled(busy).accessibilityLabel("私信作者")
            }
        }.buttonStyle(TactileButton()).font(.footnote).foregroundStyle(UniColor.secondary).lineLimit(1)
        .animation(still ? nil : UniMotion.feedback,value:heart.on)
        .animation(still ? nil : UniMotion.feedback,value:star.on)
    }

    private func contact() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let revision = auth.authenticationRevision
        do {
            let dialog = try await APIClient.shared.createConversation(peerUid: topic.author.uid, source: .topic(topic.id))
            if revision == auth.authenticationRevision { conversation = dialog }
        } catch { if revision == auth.authenticationRevision { issue = error.localizedDescription } }
    }

    private func toggle(_ control: APIClient.TopicControl, on: Bool) {
        guard !busy else { return }
        busy = true
        let revision = auth.authenticationRevision
        Task {
            defer { busy = false }
            do {
                let value = try await APIClient.shared.setTopic(topic, control, enabled: !on)
                guard revision == auth.authenticationRevision else { return }
                update(value)
                if control == .pin || !compact { ChannelStreamChange.updated(value).notify() }
            } catch { if revision == auth.authenticationRevision { issue = error.localizedDescription } }
        }
    }

    private func erase() async {
        let revision = auth.authenticationRevision
        do {
            try await APIClient.shared.deleteTopic(topic)
            guard revision == auth.authenticationRevision else { return }
            deleted()
            ChannelStreamChange.deleted(topic).notify()
        } catch { if revision == auth.authenticationRevision { issue = error.localizedDescription } }
    }
}
