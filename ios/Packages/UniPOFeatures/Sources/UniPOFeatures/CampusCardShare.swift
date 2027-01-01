import SwiftUI
import UniPOCore
import UniPOUI

import CryptoKit
import CoreImage.CIFilterBuiltins

enum CardEnvironment {
    static let space: String = {
        guard let base = CampusCard.origin(AppConfig.apiBaseURL) else { return "" }
        return SHA256.hash(data: Data(base.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }()
    static func open(_ raw: String) -> CampusLink? {
        CampusCard.resolve(raw, space: space)
    }
}

enum CardMood: String, CaseIterable, Identifiable {
    case day = "校园", night = "书架", train = "湖畔"
    var id: Self { self }
    var art: String {
        switch self { case .day: return "scene_campus"; case .night: return "scene_library"; case .train: return "scene_lake" }
    }
    var ink: Color { self == .night ? .white : Color(hex: 0x202022) }
    var paper: Color {
        switch self { case .day: return Color(hex: 0xFFFFFF); case .night: return Color(hex: 0x29292C); case .train: return Color(hex: 0xFFF7EC) }
    }
    var accent: Color {
        switch self { case .day: return Color(hex: 0x242426); case .night: return Color(hex: 0xF8F8F8); case .train: return Color(hex: 0x924727) }
    }
    static func initial(_ target: CampusLink) -> CardMood {
        switch target {
        case .activity, .discussion, .channel: return .night
        case .post, .entry, .market: return .train
        default: return .day
        }
    }
}

struct CardTrigger: View {
    let link: CampusLink
    let title: String
    var detail = ""
    var market: MarketPoster? = nil
    @State private var showing = false
    var body: some View {
        Button("分享给同学", systemImage: "square.and.arrow.up") { showing = true }
            .labelStyle(.iconOnly)
            .fullScreenCover(isPresented: $showing) { CampusCardShare(link: link, title: title, detail: detail, market:market) }
    }
}

struct CampusCardShare: View {
    let link: CampusLink
    let title: String
    let detail: String
    let market: MarketPoster?
    var onShare: () -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var mood: CardMood
    @State private var hidden: Bool
    @State private var selected: SharePayload?
    @State private var contact: CampusCard?
    @State private var compose = false
    @State private var problem: String?
    @State private var school = ""
    @State private var copied = false
    @State private var photo: ProductPhoto?
    @State private var pending: PhotoRequest?
    private struct ProductPhoto {
        let source: MarketPoster
        let owner: String
        let image: UIImage
    }
    private struct PhotoRequest: Identifiable {
        let id = UUID()
        let source: MarketPoster
        let owner: String
        let exporting: Bool
    }
    private var cover: UIImage? {
        guard phase == .active, !hidden, let photo, photo.owner == owner, photo.source == market else { return nil }
        return photo.image
    }
    private var owner: String {
        "\(auth.authenticationRevision):\(auth.profile?.id ?? 0):\(auth.profile?.schoolId ?? 0)"
    }
    private struct SharePayload: Identifiable {
        let items: [Any]
        let id = UUID()
    }

    init(link: CampusLink, title: String, detail: String = "", market: MarketPoster? = nil, onShare: @escaping () -> Void = {}) {
        self.link = link
        self.title = title
        self.detail = detail
        if case .market(let id) = link, market?.itemID == id { self.market = market }
        else { self.market = nil }
        self.onShare = onShare
        _mood = State(initialValue: CardMood.initial(link))
        if case .post = link { _hidden = State(initialValue: true) }
        else { _hidden = State(initialValue: false) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let card = CampusCard(target: link, title: hidden ? "" : title, detail: hidden ? "" : detail, space: CardEnvironment.space) {
                    ScrollView {
                        VStack(spacing: 18) {
                            if let qr = code(card.rawURL) {
                                CardCanvas(item: card, mood: mood, school: school, qr: qr, photo:cover)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .shadow(color: .black.opacity(0.11), radius: 10, y: 3)
                                    .containerRelativeFrame(.horizontal) { length, _ in min(360, length - 34) }
                                    .animation(reduced ? nil : UniMotion.change, value: mood)
                                UniChoiceBar("海报风格", selection: $mood, values: CardMood.allCases) { $0.rawValue }
                                if let market, auth.isAuthenticated { imageOption(market) }
                                Toggle("隐藏标题和摘要", isOn: $hidden)
                                Button {
                                    if let market, cover != nil {
                                        pending = PhotoRequest(source:market,owner:owner,exporting:true)
                                    } else { render(card,qr:qr,photo:nil) }
                                } label: {
                                    Label(pending?.exporting == true ? "正在核对商品…" : "生成并分享海报",
                                          systemImage: "photo").frame(maxWidth: .infinity, minHeight: 40)
                                }.buttonStyle(UniAction(primary:true)).tint(UniColor.actionFill)
                                    .disabled(pending != nil || phase != .active)
                            }
                            if auth.isAuthenticated {
                                if link.attachmentURL != nil {
                                    Button("分享到校园 PO", systemImage: "square.and.pencil") { clearPhoto(); compose = true }
                                }
                                Button("发给同学", systemImage: "paperplane") { clearPhoto(); contact = card }
                            }
                            Button("分享文字和链接", systemImage: "text.alignleft") {
                                clearPhoto()
                                let text = [card.label, card.title, card.detail, card.rawURL].filter { !$0.isEmpty }.joined(separator: "\n")
                                selected = SharePayload(items: [text])
                            }
                            Button(copied ? "已复制校园链接" : "复制校园链接", systemImage: "link") {
                                if pending != nil { clearPhoto() }
                                UIPasteboard.general.string = card.rawURL
                                copied = true
                            }
                            Text("接收方需使用同一服务并具有原文的查看权限。请先核对展示内容。")
                                .font(.footnote).foregroundStyle(.secondary)
                            if let problem { Text(problem).foregroundStyle(UniColor.danger) }
                        }.padding(17)
                    }
                } else { UniFeedback("这项内容无法分享", systemImage: "link.badge.plus") }
            }
            .navigationTitle("分享给同学").navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement: .cancellationAction) { UniBarButton(.close) { clearPhoto(); dismiss() } } }
            // UIActivityViewController owns the system share sheet.
            .sheet(item: $selected, onDismiss:clearPhoto) { value in
                ShareSheet(items: value.items, onComplete: onShare).environment(auth)
            }
            .fullScreenCover(item: $contact) { card in CardRecipients(card: card, complete: onShare) }
            .fullScreenCover(isPresented: $compose) { ComposeSheet(initialAttachment: link).environment(auth) }
        }
        .onChange(of: owner) { _, _ in
            clearPhoto()
            selected = nil
            contact = nil
            compose = false
            school = ""
            dismiss()
        }
        .onChange(of:hidden) { _, value in if value { clearPhoto() } }
        .onChange(of:market) { _,_ in clearPhoto(); selected = nil }
        .onChange(of:phase) { _, value in
            if value != .active, market != nil { clearPhoto(); selected = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for:.marketChanged)) { note in
            guard let market else { return }
            if let id = note.object as? Int64, id != market.itemID { return }
            clearPhoto()
            selected = nil
            dismiss()
        }
        .onCampusBlock(auth) { change in
            guard change.blocked, change.uid == market?.sellerUID else { return }
            clearPhoto()
            selected = nil
            dismiss()
        }
        .task(id:pending?.id) {
            if let pending { await prepare(pending) }
        }
        .task { [source = owner] in
            if auth.isAuthenticated, let calendar = try? await APIClient.shared.academicCalendar(),
               !Task.isCancelled, source == owner {
                school = calendar.schoolName
            }
        }
    }

    private func clearPhoto() {
        pending = nil
        photo = nil
    }

    private func imageOption(_ source: MarketPoster) -> some View {
        Toggle(isOn:Binding(get:{ cover != nil || pending != nil },set:{ enabled in
            clearPhoto()
            problem = nil
            if enabled {
                hidden = false
                pending = PhotoRequest(source:source,owner:owner,exporting:false)
            }
        })) {
            HStack(spacing:8) {
                if pending != nil { UniBusy().controlSize(.small) }
                Text("在海报上展示商品首图")
            }
        }.accessibilityHint("仅用于图片海报，隐藏标题时一并隐藏商品图")
    }

    private func current(_ request: PhotoRequest) -> Bool {
        pending?.id == request.id && owner == request.owner && request.source == market &&
            auth.isAuthenticated && !auth.isSessionRecoveryPending && phase == .active && !hidden && !Task.isCancelled
    }

    @MainActor private func prepare(_ request: PhotoRequest) async {
        defer { if pending?.id == request.id { pending = nil } }
        guard current(request), let viewer = auth.profile?.id else { return }
        do {
            if request.exporting {
                let latest = try await APIClient.shared.marketItem(request.source.itemID)
                guard current(request) else { return }
                guard request.source.permits(latest,viewer:viewer), let cover,
                      let card = CampusCard(target:link,title:title,detail:detail,space:CardEnvironment.space),
                      let qr = code(card.rawURL) else { throw URLError(.resourceUnavailable) }
                render(card,qr:qr,photo:cover)
            } else {
                let image: UIImage = try await request.source.preview(viewer:viewer, active:{ current(request) },
                    read:{ try await APIClient.shared.marketItem($0) }, image:{ id in
                        let data = try await APIClient.shared.communityPhoto(id,pixels:1080)
                        try Task.checkCancellation()
                        let processed = try await Task.detached(priority:.userInitiated) { try CampusJPEG.encode(data) }.value
                        guard let image = UIImage(data:processed) else { throw URLError(.cannotDecodeContentData) }
                        return image
                    })
                guard current(request) else { return }
                photo = ProductPhoto(source:request.source,owner:request.owner,image:image)
            }
        } catch {
            guard current(request) else { return }
            clearPhoto()
            problem = "商品图暂时不可用，已恢复插画。请核对预览后再分享。"
        }
    }

    @MainActor private func render(_ card: CampusCard, qr: UIImage, photo: UIImage?) {
        guard phase == .active else { return }
        let image = CardCanvas(item:card,mood:mood,school:school,qr:qr,photo:photo)
            .frame(width:360,height:480)
        let renderer = ImageRenderer(content:image)
        renderer.scale = 3
        if let result = renderer.uiImage { selected = SharePayload(items:[result]) }
        else { problem = "暂时无法生成图片，请重试" }
    }

    private func code(_ url: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.utf8)
        filter.correctionLevel = "M"
        guard let result = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(result, from: result.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

private struct CardCanvas: View {
    let item: CampusCard
    let mood: CardMood
    let school: String
    let qr: UIImage
    let photo: UIImage?

    var body: some View {
        GeometryReader { box in
            let d = box.size.width / 360
            VStack(alignment: .leading, spacing: 0) {
                if let photo {
                    mood.ink.opacity(0.05).frame(width:360*d,height:200*d)
                        .overlay { Image(uiImage:photo).resizable().scaledToFit().accessibilityLabel("商品首图") }
                        .clipped()
                } else {
                    Image(mood.art).resizable().scaledToFill().frame(width: d * 360, height: d * 200).clipped()
                }
                VStack(alignment: .leading, spacing: d * 10) {
                    Text([school, item.label].filter { !$0.isEmpty }.joined(separator: "   /   "))
                        .font(.system(size: d * 13, weight: .bold)).lineLimit(1).foregroundStyle(mood.accent)
                    Text(item.title).font(.system(size: 22*d, weight: .bold)).lineLimit(item.detail.isEmpty ? 3 : 2)
                    if !item.detail.isEmpty {
                        Text(item.detail).font(.system(size: d * 13)).lineLimit(2).opacity(0.8)
                    }
                    Spacer(minLength: d * 4)
                    Rectangle().fill(mood.ink.opacity(0.14)).frame(height: d)
                    HStack {
                        VStack(alignment: .leading, spacing: 8*d) {
                            Text("用 UniPO 扫一扫").font(.system(size: 15*d, weight: .bold))
                            Text("实际内容和状态以原页为准").font(.system(size: 11*d)).opacity(0.75)
                        }
                        Spacer()
                        Image(uiImage: qr).interpolation(.none).resizable().frame(width: 72*d, height: 72*d)
                            .padding(7*d).background(.white)
                    }
                }.padding(.horizontal, 20*d).padding(.vertical, 16*d)
            }.foregroundStyle(mood.ink).background(mood.paper)
        }
        .aspectRatio(0.75, contentMode: .fit)
        .accessibilityElement(children: .combine)
    }
}
