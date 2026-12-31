import SwiftUI
import UniPOCore
import UniPOUI

extension PostView {
    /// Older posts only supply coverUrl. Do not duplicate that image on modern records.
    var streamPhotoURLs: [String] {
        let list = (images ?? []).filter { !$0.isEmpty }
        if list.isEmpty, let coverUrl, !coverUrl.isEmpty { return [coverUrl] }
        return list
    }

    var campusPhotoCaption: CampusAttachment? {
        guard let attachment = visibleAttachment, attachment.sharesCampusPhoto(streamPhotoURLs) else { return nil }
        return attachment
    }
}

struct PostCardView: View {
    let post: PostView
    var inMailbox = false
    let onOpen: (PostView) -> Void
    var onCircleReturn: (() -> Void)? = nil
    var onDiscussion: ((PostView) -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var size
    @State private var updated: PostView?
    @State private var updateSource: PostView?
    @State private var sourceRevision = UUID()
    @State private var viewing: ImageViewerTarget?
    @State private var reporting = false
    @State private var sharing = false
    @State private var conversation: ConversationView?
    @State private var readingDiscussion: PostView?
    @State private var busy = false
    @State private var error: String?
    private var row: PostView {
        if let updated, updateSource == post { return updated }
        return post
    }

    private func applyUpdate(_ value: PostView) {
        // A local metrics update belongs to the exact server row it was based on.
        // If a later page redacts its attachment, drop the old snapshot immediately.
        updateSource = post
        var value = value
        if value.attachment?.requiresPreviewRefresh == true, post.attachment?.target != value.attachment?.target {
            value.attachment = post.attachment
        }
        updated = value
    }
    private var photos: [String] { row.streamPhotoURLs }
    private var bodyText: String {
        let text = row.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == row.title ? "" : text
    }
    private var subject: String {
        if row.status == "pending" { return "审核中" }
        if row.expired == true { return "已过期" }
        if row.isLetter { return "表白墙" }
        let audience = ["school": "全校", "college": "学院", "major": "专业"][row.board] ?? "校园"
        // Editors and college operators can also hold POST_OFFICIAL.
        if row.official == true { return audience + " · 校园运营发布" }
        if let wall = row.wall, wall.kind == "QUESTION" { return audience + " · " + wall.label() }
        return audience
    }

    var body: some View {
        VStack(spacing: 0) {
            if inMailbox && row.isLetter { letterRow; Divider() }
            else { standardRow.campusSurface() }
        }
        .onChange(of: post) { _, _ in
            sourceRevision = UUID()
            updated = nil
            updateSource = nil
        }
        .applyingPostMetrics(auth) { change in
            if change.post == row.id { applyUpdate(change.apply(row)) }
        }
        .onChange(of: auth.authenticationRevision) { _, _ in
            sourceRevision = UUID()
            updated = nil
            updateSource = nil
            conversation = nil
            readingDiscussion = nil
            busy = false
            sharing = false
            reporting = false
            viewing = nil
            error = nil
        }
        .onChange(of: photos) { _, _ in viewing = nil }
        .onReceive(NotificationCenter.default.publisher(for: .unipoPostUpdated)) { note in
            if let entry = note.object as? PostView, entry.id == post.id { applyUpdate(entry) }
        }
        .fullScreenCover(item: $viewing) { target in PostImageViewer(urls: target.urls, index: target.index) }
        .fullScreenCover(isPresented: $reporting) { ReportSheet(target: .post(id: row.id)) }
        .fullScreenCover(item: $conversation) { MessagesView(initialConversation: $0).environment(auth) }
        .fullScreenCover(item: $readingDiscussion, onDismiss: onCircleReturn) { item in
            PostDetailView(post:item,startAtComments:true)
                .environment(auth)
        }
        .fullScreenCover(isPresented: $sharing) {
            let revision = auth.authenticationRevision
            let school = auth.profile?.schoolId
            let postID = row.id
            CampusCardShare(link: .post(row.id), title: row.title, detail: String(bodyText.prefix(100))) {
                Task { await markShare(postID, revision: revision, school: school) }
            }
        }
    }

    private var standardRow: some View {
            let preview = CampusPreview.body(row.isLetter ? row.content : bodyText)
            return VStack(alignment: .leading, spacing: 6) {
                    author
                    Button { onOpen(row) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            if row.isLetter {
                                Text(row.letterHeading).font(.system(.headline,design:.serif,weight:.semibold))
                                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                            } else if !row.title.isEmpty && !preview.hasPrefix(row.title) {
                                Text(row.title).uniFont(17, weight: .semibold).foregroundStyle(UniColor.ink).lineLimit(size.isAccessibilitySize ? nil : 2)
                            }
                            if !preview.isEmpty {
                                Text(verbatim:preview).uniFont(15).lineSpacing(row.isLetter ? 5 : 3)
                                    .lineLimit(size.isAccessibilitySize ? 6 : (photos.isEmpty ? 5 : 3))
                            }
                            if let wall = row.wall, wall.kind != "QUESTION" { WallPostSummary(wall: wall) }
                        }
                        .foregroundStyle(UniColor.inkSoft)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityIdentifier("campus.post.\(row.id)")
                    AuthorSignature(labels: row.authorLabels)
                    if !photos.isEmpty { media }
                    if row.hasVisibleLink { PostLinkChips(post: row) }
                    PostGuideDoor(post: row)
                    if row.campusPhotoCaption == nil, let attachment = row.visibleAttachment {
                        CampusAttachmentView(card: attachment, onCircleReturn: onCircleReturn)
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(UniColor.danger).fixedSize(horizontal: false, vertical: true)
                    }
                    if row.status != "pending" { controls }
            }
            .padding(.horizontal, 15).padding(.top, 10).padding(.bottom, 1)
    }

    private var letterRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { onOpen(row) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    MailHeading(post: row)
                    Text(verbatim:CampusPreview.body(row.content)).font(.body).lineSpacing(5).lineLimit(4)
                        .foregroundStyle(UniColor.inkSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).multilineTextAlignment(.leading)
            if !photos.isEmpty { media }
            AuthorSignature(labels: row.authorLabels)
            if row.campusPhotoCaption == nil, let attachment = row.visibleAttachment {
                CampusAttachmentView(card: attachment, onCircleReturn: onCircleReturn)
            }
            HStack(spacing: 7) {
                UserProfileLink(uid: row.author.uid, name: row.author.nickname) {
                    HStack(spacing: 6) {
                        UniAvatar(url: row.author.avatarUrl, name: row.author.nickname, size: 24, shape: .circle)
                        Text(row.author.nickname).font(.footnote).lineLimit(1).foregroundStyle(.secondary)
                    }
                }.disabled(!StudentPlate.visibleUID(row.author.uid))
                Spacer()
                if auth.profile?.id != row.author.id {
                    if StudentPlate.visibleUID(row.author.uid) {
                        Button("私信回信") { perform(.message) }.font(.footnote.weight(.semibold)).tint(UniColor.link)
                    }
                    UniMenu {
                        UniMenuOption("举报", systemImage: "flag") {
                            if auth.isAuthenticated { reporting = true } else { auth.requireLogin() }
                        }
                    } label: {
                        Image(systemName: "ellipsis").foregroundStyle(UniColor.tertiary).frame(width: 44, height: 44)
                    }.accessibilityLabel("来信选项")
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(UniColor.danger) }
            controls
        }.padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 3)
    }

    private var author: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 2) {
                PostStudentName(post:row)
                Text([RelativeTime.text(from: row.publishedAt ?? row.createdAt), subject]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .uniFont(12).foregroundStyle(UniColor.secondary)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                if size >= .xxLarge { laneStamp }
            }
            .padding(.leading, size.isAccessibilitySize ? 0 : 48)
            .overlay(alignment: .leading) {
                if !size.isAccessibilitySize {
                    UserProfileLink(uid: row.author.uid, name: row.author.nickname) {
                        UniAvatar(url: row.author.avatarUrl, name: row.author.nickname, size: 38, shape: .circle)
                    }.disabled(!StudentPlate.visibleUID(row.author.uid)).accessibilityHidden(true)
                }
            }
            Spacer(minLength: 1)
            if size < .xxLarge { laneStamp }
            UniMenu {
                UniMenuOption("查看全文", systemImage: "text.alignleft") { onOpen(row) }
                if auth.profile?.id != row.author.id {
                    if StudentPlate.visibleUID(row.author.uid) {
                        UniMenuOption("私信作者", systemImage: "paperplane") { perform(.message) }
                    }
                    UniMenuOption("举报", systemImage: "flag") {
                        if auth.isAuthenticated { reporting = true } else { auth.requireLogin() }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.callout.weight(.semibold))
                    .foregroundStyle(UniColor.tertiary).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("更多操作").accessibilityIdentifier("post.options.\(row.id)")
        }
    }

    private var laneStamp: some View { PostSourceMark(post:row) }

    @ViewBuilder
    private var media: some View {
        if let caption = row.campusPhotoCaption {
            VStack(spacing:0) {
                photoStrip(paired:true)
                CampusAttachmentView(card:caption,asCaption:true)
            }
            .clipShape(RoundedRectangle(cornerRadius:13,style:.continuous))
        } else {
            photoStrip(paired:false)
        }
    }

    private func photoStrip(paired: Bool) -> some View {
        let shown = Array(photos.prefix(3))
        return HStack(spacing: 3) {
            ForEach(shown.indices, id: \.self) { index in
                Button { viewing = ImageViewerTarget(urls: photos, index: index) } label: {
                    UniColor.mist
                        .aspectRatio(paired ? 2.32 : shown.count == 1 ? 1.92 : (shown.count == 2 ? 1.55 : 1.14), contentMode: .fit)
                        .overlay {
                            if let url = AppConfig.absoluteURL(shown[index]) {
                                RemoteImage(url: url) { phase in
                                    if case .success(let image) = phase { image.resizable().scaledToFill() }
                                    else if case .failure = phase { Image(systemName: "photo").foregroundStyle(.secondary) }
                                }
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if index == 2 && photos.count > 3 {
                                Text("+\(photos.count - 3)").font(.caption.bold()).foregroundStyle(.white)
                                    .padding(6).background(.black.opacity(0.56), in: Capsule()).padding(5)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: paired ? 0 : 3, style: .continuous))
                }
                .accessibilityLabel("查看第 \(index + 1) 张，共 \(photos.count) 张图片")
                .accessibilityIdentifier("campus.post.\(row.id).photo.\(index)")
                .buttonStyle(TactileButton(scale:0.985))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: paired ? 0 : 13, style: .continuous))
        .frame(maxWidth: !paired && photos.count == 1 ? 259 : .infinity, alignment: .leading)
    }

    private var controls: some View {
        let heart = ImmediateReactions.shared.resolve(.heart,for:row,revision:auth.authenticationRevision)
        let bookmark = ImmediateReactions.shared.resolve(.save,for:row,revision:auth.authenticationRevision)
        return HStack(spacing: 0) {
            StreamMetric(symbol:"arrowshape.turn.up.right",title:"分享",count:row.shareCount ?? 0) { sharing = true }
            StreamMetric(symbol:"bubble.right",title:"评论",count:row.commentTotal) {
                if let onDiscussion { onDiscussion(row) }
                else { readingDiscussion = row }
            }
            .accessibilityIdentifier("campus.post.\(row.id).comments")
            StreamMetric(symbol:bookmark.on ? "bookmark.fill" : "bookmark",title:bookmark.on ? "取消收藏" : "收藏",
                         count:bookmark.count,tint:bookmark.on ? UniColor.link : UniColor.tertiary) { perform(.save) }
            StreamMetric(symbol:heart.on ? "heart.fill" : "heart",title:heart.on ? "取消点赞" : "点赞",
                         count:heart.count,tint:heart.on ? UniColor.link : UniColor.tertiary) { perform(.like) }
        }
    }

    private enum Action { case like, save, message }
    private func perform(_ action: Action) {
        guard auth.isAuthenticated else { auth.requireLogin(); return }
        error = nil
        if action != .message {
            campusReaction(action == .like ? .heart : .save,on:row,using:auth) { error = $0 }
            return
        }
        guard !busy, StudentPlate.visibleUID(row.author.uid) else { return }
        let rev = auth.authenticationRevision
        let id = row.id
        busy = true
        Task {
            defer { if rev == auth.authenticationRevision { busy = false } }
            do {
                let result = try await APIClient.shared.createConversation(peerUid: row.author.uid, source: .post(id))
                if rev == auth.authenticationRevision { conversation = result }
            } catch let issue {
                if rev == auth.authenticationRevision { error = issue.localizedDescription }
            }
        }
    }

    private func broadcast(_ entry: PostView) {
        applyUpdate(entry)
        NotificationCenter.default.post(name: .unipoPostUpdated, object: entry)
    }

    private func markShare(_ postID: Int64, revision: UInt64, school: Int64?) async {
        guard auth.isAuthenticated, auth.authenticationRevision == revision,
              auth.profile?.schoolId == school, row.id == postID else { return }
        let source = sourceRevision
        if let result = try? await APIClient.shared.sharePost(id: postID, expectedRevision: revision),
           revision == auth.authenticationRevision, school == auth.profile?.schoolId,
           sourceRevision == source, row.id == postID {
            var next = row
            next.shareCount = result.shareCount ?? ((row.shareCount ?? 0) + 1)
            broadcast(next)
        }
    }
}

struct PostGuideDoor: View {
    let post: PostView
    @Environment(AuthStore.self) private var auth
    @State private var open = false
    var body: some View {
        if let id = post.activeGuide {
            Button { open = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "book.closed.fill").font(.title3).foregroundStyle(UniColor.jade)
                        .frame(width: 36, height: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("专业指南").font(.caption).foregroundStyle(UniColor.jade)
                        Text(post.guideTitle ?? "查看专业指南").font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward").font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(9).multilineTextAlignment(.leading)
                .background(UniColor.jade.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale: 0.985))
            .fullScreenCover(isPresented: $open) { SchoolSheet { GuideByID(id: id) }.environment(auth) }
        }
    }
}

struct GuideByID: View {
    let id: String
    @Environment(AuthStore.self) private var auth
    @State private var book = PathwayBook()
    var body: some View {
        Group {
            if !auth.isAuthenticated {
                UniEmptyState(icon: "map", title: "专业与成长", message: "登录后可查看适用于本校的指南。",
                              actionTitle: "登录") { auth.requireLogin() }
            } else if let map = book.map {
                if map.topics.contains(where: { $0.id == id }) { PathwayDetailView(book: book, topicID: id) }
                else { UniFeedback("这份指南已调整", systemImage: "book.closed") }
            } else if let problem = book.failure {
                UniErrorState(problem) { Task { await book.load() } }
            } else { UniBusy() }
        }
        .task(id: auth.authenticationRevision) {
            book = PathwayBook()
            if auth.isAuthenticated { await book.load() }
        }
    }
}

enum RelativeTime {
    static func text(from raw: String?) -> String {
        guard let raw, let date = parse(raw) else { return "" }
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: date)
    }

    private static func parse(_ raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

/// Source marks stay subordinate to the author. Tags typed by the author remain in the text.
struct PostSourceMark: View {
    let post: PostView
    @Environment(\.dynamicTypeSize) private var size

    private var symbol: String {
        if post.isPathwayExperience { return "book.closed" }
        if post.isLetter { return post.stamp.letterSymbol }
        switch post.campusLane {
        case .question: return "questionmark.circle"
        case .buddy: return "person.2"
        case .item: return "mappin"
        case .letter: return "envelope"
        case .fun: return "sparkles"
        case .club: return "megaphone"
        default: return "pencil.line"
        }
    }

    var body: some View {
        HStack(spacing:4) {
            Image(systemName:symbol).font(.caption).accessibilityHidden(true)
            Text(post.streamSourceTitle).uniFont(12,weight:.medium)
                .lineLimit(size.isAccessibilitySize ? nil : 1)
        }
        .foregroundStyle(post.campusLane == .question ? UniColor.link : UniColor.tertiary)
        .accessibilityElement(children:.combine)
        .accessibilityLabel((post.isLetter ? "邮票 " : "来源 ") + post.streamSourceTitle)
    }
}
