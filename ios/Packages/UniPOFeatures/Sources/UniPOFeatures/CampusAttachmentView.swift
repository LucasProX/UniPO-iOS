import SwiftUI
import UniPOCore
import UniPOUI

struct CampusAttachmentView: View {
    let card: CampusAttachment
    var compact = true
    var asCaption = false
    var onCircleReturn: (() -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @Environment(\.dynamicTypeSize) private var size
    @State private var showing: CampusDestination?
    @State private var itemPhoto: ImageViewerTarget?
    // Unknown, unavailable or redirected private references must not display old metadata.
    // A nonmember invitation always has its own CIRCLE payload and public channel route.
    private var destination: CampusLink? {
        guard card.state != "UNAVAILABLE", let target = card.target else { return nil }
        switch (card.kind, target) {
        case ("MARKET", .market):
            return ["", "LISTED", "RESERVED"].contains(card.state ?? "") ? target : nil
        case ("FILE", .resource), ("TOPIC", .discussion):
            return card.state != "JOIN" ? target : nil
        case ("CIRCLE", .channel), ("POST", .post), ("GUIDE", .guide), ("PRACTICE", .practice),
             ("POLL", .entry), ("CAT", .entry), ("DISH", .entry), ("PLACE", .entry):
            return target
        default: return nil
        }
    }
    private var tone: UniInsetAccent {
        guard destination != nil else { return .neutral }
        switch card.kind {
        case "MARKET", "DISH": return .peach
        case "CAT": return .sun
        case "FILE": return CampusDocumentFormat(suffix: card.resourceType).tone
        case "PRACTICE", "PLACE": return .aqua
        case "POLL": return .rose
        default: return .graphite
        }
    }
    private var accent: Color { tone.ink }
    private var symbol: String {
        switch card.kind {
        case "MARKET": return "bag"
        case "CIRCLE": return "person.2"
        case "TOPIC": return "bubble.left"
        case "FILE": return "doc.text"
        case "PRACTICE": return "target"
        case "GUIDE": return "text.book.closed"
        case "PLACE": return "mappin.and.ellipse"
        case "POLL": return "chart.bar"
        case "CAT": return "pawprint"
        case "DISH": return "fork.knife"
        default: return "text.quote"
        }
    }
    private var isPhoto: Bool { ["MARKET", "CAT", "DISH", "PLACE"].contains(card.kind) }
    private var isQuote: Bool { card.kind == "POST" || card.kind == "TOPIC" }
    private var detail: String? {
        if case .entry? = card.target { return card.entryCategory }
        guard let detail = card.detail, !detail.isEmpty, detail != card.label else { return nil }
        return detail
    }

    var body: some View {
        Group {
            if let destination, let wall = card.itemNotice {
                LostItemPanel(wall: wall, title: card.title, text: card.quotedText ?? "",
                              open: { showing = .link(destination) }, identifier: "attachment.lost") {
                    if let images = card.images, !images.isEmpty {
                        let layout = PostMediaGrid.layout(for: min(images.count, PostMediaGrid.maxCells))
                        PostMediaGrid(urls: images, spacing: 3, cornerRadius: 13) { index in
                            itemPhoto = ImageViewerTarget(urls: images, index: index)
                        }
                        .aspectRatio(images.count == 1 ? 1.95 : CGFloat(layout.columns) / CGFloat(layout.rows), contentMode: .fit)
                    }
                } actions: { EmptyView() }
            } else if asCaption { preview }
            else { preview.uniInsetCard(tone, radius: compact ? 18 : 21) }
        }
        .fullScreenCover(item: $showing, onDismiss: {
            if card.requiresPreviewRefresh || card.kind == "CIRCLE" { onCircleReturn?() }
        }) { $0.destination.environment(auth) }
        .fullScreenCover(item: $itemPhoto) { value in PostImageViewer(urls: value.urls, index: value.index) }
        .onChange(of: auth.authenticationRevision) { _, _ in showing = nil; itemPhoto = nil }
        .onChange(of: card.images) { _, _ in itemPhoto = nil }
        .onChange(of: destination) { _, _ in showing = nil; itemPhoto = nil }
    }

    @ViewBuilder private var preview: some View {
        if let target = destination {
            Button { showing = .link(target) } label: {
                HStack(spacing: 11) {
                    if asCaption { captionBody }
                    else if isPhoto { photoBody }
                    else if isQuote { quoteBody }
                    else if card.kind == "FILE" { fileBody }
                    else { actionBody }
                    if !size.isAccessibilitySize {
                        Image(systemName: "chevron.forward").font(.caption2.weight(.semibold))
                            .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
                    }
                }
                .padding(.leading, isPhoto && !asCaption ? 8 : 13)
                .padding(.vertical, isPhoto && !asCaption ? 8 : 11).padding(.trailing, 12)
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale: 0.985))
            .accessibilityElement(children: .combine)
            .accessibilityHint("打开" + card.label)
        } else {
            Label("关联内容暂不可见", systemImage: "link").font(.footnote).padding(12)
                .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(UniColor.secondary)
        }
    }

    @ViewBuilder private var captionBody: some View {
        if !size.isAccessibilitySize {
            UniInsetIcon(symbol, accent: tone, size: 35)
        }
        VStack(alignment:.leading,spacing:3) {
            headline
            Text(card.label + (detail.map { " · " + $0 } ?? ""))
                .font(.caption).foregroundStyle(UniColor.secondary).lineLimit(size.isAccessibilitySize ? nil : 2)
            entrySummary
            if size.isAccessibilitySize, let price = card.action {
                Text(price).font(.subheadline.bold()).foregroundStyle(UniInsetAccent.peach.ink)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
        if !size.isAccessibilitySize, let price = card.action {
            Text(price).font(.subheadline.bold().monospacedDigit()).foregroundStyle(UniInsetAccent.peach.ink)
                .layoutPriority(1)
        }
    }

    @ViewBuilder private var photoBody: some View {
        if !size.isAccessibilitySize { thumbnail(side: compact ? 79 : 96) }
        VStack(alignment: .leading, spacing: 4) {
            headline
            if card.kind == "DISH" || card.kind == "PLACE" {
                Text(card.label + (detail.map { " · " + $0 } ?? ""))
                    .font(.caption).foregroundStyle(UniColor.secondary).lineLimit(size.isAccessibilitySize ? nil : 2)
                entrySummary
            } else {
                ViewThatFits(in: .horizontal) {
                    if let detail { Text(detail).fixedSize(horizontal: true, vertical: false) }
                    Text(card.label)
                }.font(.caption).foregroundStyle(UniColor.secondary)
            }
            if card.kind == "MARKET" {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) { offer }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 3) { offer }
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let action = card.action {
                Text(action).font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var entrySummary: some View {
        if let summary = card.entrySummary {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if !size.isAccessibilitySize {
                    Image(systemName: card.kind == "POLL" ? (card.state == "CLOSED" ? "checkmark.circle" : "clock") : "mappin")
                        .font(.caption).accessibilityHidden(true)
                }
                Text(summary).font(.footnote).monospacedDigit()
                    .lineLimit(size.isAccessibilitySize ? nil : compact ? 2 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(card.kind == "POLL" && card.state == "OPEN" ? accent : UniColor.secondary)
        }
    }

    @ViewBuilder private var offer: some View {
        if let cents = card.priceCents {
            Text(cents == 0 ? "免费送" : CampusAttachment.price(cents))
                .font(.headline.bold()).foregroundStyle(UniInsetAccent.peach.ink).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.78)
        }
        if card.state == "RESERVED" {
            Text("暂不在售").font(.caption.weight(.medium)).foregroundStyle(UniInsetAccent.sun.ink)
        }
    }

    @ViewBuilder private var quoteBody: some View {
        if !size.isAccessibilitySize {
            Image(systemName: "quote.opening").font(.title2.bold())
                .foregroundStyle(tone.illustration)
                .frame(maxHeight: .infinity, alignment: .top).accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(card.kind == "TOPIC" ? detail.map { "来自 " + $0 } ?? card.label : card.label)
                .font(.caption.weight(.medium)).foregroundStyle(accent).lineLimit(size.isAccessibilitySize ? nil : 1)
            Text(card.title).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
                .lineLimit(size.isAccessibilitySize ? nil : compact ? 2 : 3)
            if let text = card.quotedText {
                Text(text).font(.footnote).foregroundStyle(UniColor.secondary)
                    .lineLimit(size.isAccessibilitySize ? nil : compact ? 2 : 4)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var fileBody: some View {
        if !size.isAccessibilitySize {
            CampusDocumentGlyph(format: CampusDocumentFormat(suffix: card.resourceType), height: 46)
        }
        VStack(alignment: .leading, spacing: 5) {
            headline
            if let name = card.resourceName, name != card.title {
                Text(name).font(.footnote).foregroundStyle(UniColor.ink)
                    .lineLimit(size.isAccessibilitySize ? nil : 1).truncationMode(.middle)
            }
            Text(detail ?? "圈内共享文件").font(.caption).foregroundStyle(UniColor.secondary)
                .lineLimit(size.isAccessibilitySize ? nil : 1).truncationMode(.middle)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var actionBody: some View {
        if !size.isAccessibilitySize { thumbnail(side: compact ? 39 : 48) }
        VStack(alignment: .leading, spacing: 4) {
            Text(card.label + (detail.map { "  ·  " + $0 } ?? ""))
                .font(.caption.weight(.medium)).foregroundStyle(accent)
                .lineLimit(size.isAccessibilitySize ? nil : card.state == "JOIN" || card.kind == "POLL" ? 2 : 1)
            headline
            entrySummary
        }.frame(maxWidth: .infinity, alignment: .leading)
        if let action = card.action, !size.isAccessibilitySize {
            Text(action).font(.footnote.weight(.semibold)).foregroundStyle(accent).lineLimit(1)
                .layoutPriority(1)
        }
    }

    private var headline: some View {
        Text(card.title).font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
            .lineLimit(size.isAccessibilitySize ? nil : 2)
    }

    private func thumbnail(side: CGFloat) -> some View {
        ZStack {
            UniInsetIcon(symbol, accent: tone, size: side)
            if ["MARKET","TOPIC","FILE"].contains(card.kind) ||
                (card.kind == "POLL" && MediaURL.localID(card.coverUrl) != nil) {
                // Keep restricted images out of the persistent public URL cache.
                CampusPrivateThumbnail(path:card.coverUrl) { Color.clear }
                    .frame(width:side,height:side)
            } else if let cover = card.coverUrl, !cover.isEmpty {
                RemoteImage(url: AppConfig.absoluteURL(cover)) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() }
                }.frame(width: side, height: side)
            }
        }.frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: isPhoto ? 14 : side * 0.32, style: .continuous)).accessibilityHidden(true)
    }
}
/// Always resolve membership before presenting a file, including a deep link opened from outside.
struct SharedFileDestination: View {
    let circle: Int64
    let file: Int64
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var verified: String?
    @State private var data: ChannelFile?
    @State private var problem: String?
    @State private var attempt = 0
    @State private var writing = false
    private var available: Bool { phase != .background && !auth.resolvingCircleAccess }
    private var scope: String { "\(auth.circleAccessScope)|\(available)|\(circle)|\(file)|\(attempt)" }

    var body: some View {
        ScrollView {
            details.padding(18).frame(maxWidth:.infinity,alignment:.topLeading)
        }
        .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .navigationTitle("共享文件").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if available, verified == scope, let data {
                UniTopItem(placement:.topBarTrailing) { ChannelSaveButton(file:data) }
            }
        }
        .fullScreenCover(isPresented:$writing) { ComposeSheet(initialAttachment:.resource(circle,file)).environment(auth) }
        .task(id:scope) { await loadFile() }
        .onChange(of:phase) { _, value in
            if value == .background { conceal() }
        }
        .onCampusBlock(auth) { _ in conceal(); attempt += 1 }
        .onReceive(NotificationCenter.default.publisher(for:.channelsChanged)) { event in
            if let left = event.object as? Int64, left == circle {
                conceal()
                dismiss()
            } else if event.object == nil {
                conceal()
                attempt += 1
            }
        }
    }

    private var details: some View {
        VStack(alignment:.leading,spacing:16) {
            if available, verified == scope, let data {
                ChannelFileLink(file: data)
                    .padding(14)
                    .uniInsetCard(CampusDocumentFormat(suffix: data.fileExtension).tone)
                if let intro = data.description { Text(intro).font(.subheadline) }
                Divider()
                UserProfileLink(uid: data.author.uid, name: data.author.nickname) {
                    HStack {
                        UniAvatar(url: data.author.avatarUrl, name: data.author.nickname, size: 28, shape: .circle)
                        Text(data.author.nickname)
                    }
                }
                ResourceInquiryButton(file:data)
                Button("附到校园 PO", systemImage: "square.and.pencil") { writing = true }
                Text("只有本圈成员可以查看文件。请尊重上传者的分享范围。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let problem {
                UniErrorState(problem) { attempt += 1 }
            } else { UniBusy() }
        }
    }

    private func loadFile() async {
        let identity = scope
        conceal()
        guard available else { return }
        do {
            let result = try await APIClient.shared.channelFile(circle: circle, file: file)
            guard !Task.isCancelled, identity == scope, available else { return }
            guard result.circleId == circle && result.id == file else { throw ToolIssue("文件已不可见") }
            data = result
            verified = identity
        } catch {
            if !Task.isCancelled && identity == scope && available { problem = error.localizedDescription }
        }
    }

    private func conceal() {
        verified = nil
        data = nil
        problem = nil
        writing = false
    }
}
