import SwiftUI
import UniPOCore
import UniPOUI

import PhotosUI
import UniformTypeIdentifiers

struct ChatEntryNote: View {
    let note: String
    let close: () -> Void
    var body: some View {
        HStack {
            Text(note).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength:4)
            UniBarButton(.close, action: close)
                .buttonStyle(TactileButton()).foregroundStyle(UniColor.inkSoft)
        }.padding(.horizontal,16)
    }
}

struct ChatEntry<Actions: View>: View {
    @Binding var text: String
    let file: RoomFile?
    let focus: Binding<Bool>
    let sending, valid: Bool
    let receipt: Int
    let limit: Int
    let menuTitle: String
    let attach: (RoomFile?) -> Void
    let send: () -> Void
    var mention: RoomMentionText? = nil
    var removeMention: () -> Void = {}
    @ViewBuilder let menu: () -> Actions

    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var size
    @State private var photo = false
    @State private var picked: PhotosPickerItem?
    @State private var files = false
    @State private var preparing = false
    @State private var issue: String?
    @State private var image: UIImage?
    @State private var request = UUID()
    @State private var revision: UInt64?
    @State private var keyboard = ChatKeyboard()

    private var maxInputLines: Int {
        if heightClass == .compact { return 2 }
        if focus.wrappedValue && (size.isAccessibilitySize || file != nil) { return 2 }
        return 5
    }

    private var count: Int { text.trimmingCharacters(in:.whitespacesAndNewlines).utf16.count }
    private var ready: Bool { valid && count <= limit && !preparing && !sending }
    var body: some View {
        VStack(spacing:0) {
            if let issue { ChatEntryNote(note:issue) { self.issue = nil } }
            if let file { preview(file).disabled(sending || preparing).transition(reduced ? .identity : .incomingDraft) }
            controls
            if count > limit - 100 {
                Text("\(count)/\(limit)").font(.caption.monospacedDigit())
                    .foregroundStyle(count > limit ? UniColor.danger : UniColor.secondary)
                    .frame(maxWidth:.infinity,alignment:.trailing).padding(.horizontal,18)
            }
        }
        .animation(reduced ? nil : UniMotion.transition, value:file != nil)
        .onChange(of:auth.authenticationRevision) { _,_ in reset() }
        .onDisappear { if !photo && !files && picked == nil { reset() } }
        .coversChat(photo || files)
        .photosPicker(isPresented:$photo,selection:$picked,matching:.images)
        .task(id:picked) {
            if let picked {
                await prepare { try await ChatImport.photo(picked) }
                self.picked = nil
            }
        }
        .fileImporter(isPresented:$files,allowedContentTypes:[.pdf,.plainText,UTType(filenameExtension:"md") ?? .text]) { result in
            guard revision == auth.authenticationRevision else { return }
            switch result {
            case .success(let url): Task { await prepare { try await ChatImport.document(url) } }
            case .failure(let error): if (error as? CocoaError)?.code != .userCancelled { issue = error.localizedDescription }
            }
        }
    }

    private var controls: some View {
        HStack(alignment:.bottom,spacing:4) {
            UniMenu {
                UniMenuOption("照片",systemImage:"photo.on.rectangle") { select(image:true) }
                UniMenuOption("PDF 或文本文件",systemImage:"doc") { select(image:false) }
                menu()
            } label: {
                Group {
                    if preparing { UniBusy() }
                    else {
                        Image(systemName:"plus").font(.system(size:18,weight:.medium))
                            .frame(width:34,height:34).background(UniColor.paper,in:Circle())
                    }
                }.frame(width:44,height:44)
            }.accessibilityLabel(menuTitle).foregroundStyle(UniColor.secondary).disabled(sending || preparing)
            let hint = file == nil ? "发消息…" : "添加说明（选填）"
            ChatTextView(text: $text, focused: focus, hint: hint, keyboard: keyboard,
                         mention: mention, removeMention: removeMention, maxLines: maxInputLines,
                         locked: sending || preparing, ready: ready, send: send)
                .frame(maxWidth:.infinity, minHeight:44)
                .background(UniColor.paper,in:RoundedRectangle(cornerRadius:19,style:.continuous))
                .uniKeepsChatKeyboard()
            SocialSendButton(ready: ready, sending: sending, receipt: receipt) {
                keyboard.send(text: text, mention: mention, send)
            }
            .accessibilityIdentifier("chat.send")
            .uniKeepsChatKeyboard()
        }
        .padding(.leading,7).padding(.trailing,10)
    }

    private func preview(_ item: RoomFile) -> some View {
        HStack(spacing:10) {
            if let image {
                Image(uiImage:image).resizable().scaledToFill().frame(width:40,height:40)
                    .clipShape(RoundedRectangle(cornerRadius:9))
            } else {
                Image(systemName:item.type == "image/jpeg" ? "photo" : "doc.fill").foregroundStyle(UniColor.link)
            }
            VStack(alignment:.leading,spacing:2) {
                Text(item.type == "image/jpeg" ? "照片" : item.name).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(RoomDocumentCard.size(item.data.count) + " · 附件不会存入草稿")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            UniBarButton(.clear, title: "移除附件") { attach(nil) }
                .buttonStyle(TactileButton()).foregroundStyle(UniColor.secondary)
        }
        .padding(.leading,18).padding(.trailing,8).padding(.bottom,5)
        .task(id:item) {
            image = item.type == "image/jpeg" ? (try? ToolImaging.decode(item.data,limit:128)) : nil
        }
        .onDisappear { image = nil }
    }

    private func select(image: Bool) {
        request = UUID()
        revision = auth.authenticationRevision
        issue = nil
        if image { photo = true } else { files = true }
    }

    private func reset() {
        request = UUID()
        revision = nil
        preparing = false
        picked = nil
        photo = false
        files = false
        image = nil
        issue = nil
    }

    private func prepare(_ read: () async throws -> RoomFile) async {
        guard revision == auth.authenticationRevision else { return }
        let token = request
        preparing = true
        defer { if token == request { preparing = false } }
        do {
            let item = try await read()
            guard !Task.isCancelled, token == request, revision == auth.authenticationRevision else { return }
            attach(item)
        } catch {
            guard !Task.isCancelled, token == request, revision == auth.authenticationRevision else { return }
            issue = error.localizedDescription
        }
    }
}

struct DirectEntry: View {
    let store: MessagesStore
    @Binding var route: CampusDestination?
    let open: (Int64) -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var typing = false

    private func review(_ price: MarketPriceReview) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Label(price.previousCents == nil ? "请确认商品标价" : "商品标价有变化",systemImage:"tag")
                .font(.subheadline.weight(.semibold))
            Text(verbatim:price.title).font(.footnote).lineLimit(2)
            Text("原标价 \(price.previousCents.map(CampusMoney.price) ?? "未记录")   ·   现标价 \(CampusMoney.price(price.currentCents))")
                .monospacedDigit().font(.subheadline.weight(.medium))
            Text("消息未发送。更新卡片后，请再点发送。").font(.footnote).foregroundStyle(.secondary)
            HStack(spacing:12) {
                Button("保留原稿") { store.resolvePriceReview(price,update:false) }
                    .foregroundStyle(.secondary).frame(minHeight:44)
                Spacer(minLength:0)
                Button("更新卡片") { store.resolvePriceReview(price,update:true) }
                    .fontWeight(.semibold).frame(minHeight:44)
            }.font(.subheadline)
        }
        .padding(.horizontal,14).padding(.top,12)
        .background(UniColor.surface,in:RoundedRectangle(cornerRadius:16,style:.continuous))
        .padding(.horizontal,12)
    }

    private func send(to conversation: Int64?, viewer: TeamViewer) {
        guard let conversation, viewer == TeamViewer(auth), conversation == store.selected?.id,
              phase == .active else { return }
        let text = store.draft, attachment = store.draftFile
        let source = store.draftSource, reply = store.replyToId
        Task {
            guard viewer == TeamViewer(auth), phase == .active, conversation == store.selected?.id,
                  store.draft == text, store.draftFile == attachment, store.replyToId == reply,
                  store.draftSource == source else { return }
            await store.send()
        }
    }

    var body: some View {
        let conversation = store.selected?.id
        let viewer = TeamViewer(auth)
        let text = Binding<String>(get: { store.draft }, set: { value in
            guard viewer == TeamViewer(auth), conversation == store.selected?.id, !store.isSending else { return }
            store.draft = value
        })
        return VStack(spacing:0) {
            if let price = store.priceReview {
                review(price)
            } else if store.replyToId == nil, let source = store.draftSource {
                HStack(spacing: 6) {
                    if typing {
                        Button { route = source.route } label: {
                            HStack(spacing: 7) {
                                Image(systemName: source.symbol).foregroundStyle(source.tint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.priceCents.map { "标价 " + CampusMoney.price($0) } ?? source.label)
                                        .font(.caption2.bold()).foregroundStyle(source.tint).lineLimit(1)
                                    Text(source.title).font(.footnote.weight(.medium)).lineLimit(1)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(source.route == nil)
                        .accessibilityLabel("随消息发送，" + source.label + "，" + source.title)
                        .accessibilityValue(source.priceCents.map { "标价 " + CampusMoney.price($0) } ?? "")
                        .accessibilityIdentifier("direct.draft.\(source.type.lowercased()).\(source.id)")
                    } else {
                        SourceButton(source: source, route: $route)
                            .accessibilityIdentifier("direct.draft.\(source.type.lowercased()).\(source.id)")
                        Spacer(minLength: 0)
                    }
                    UniBarButton(.clear, title: "移除来源") { store.draftSource = nil }
                        .buttonStyle(TactileButton()).foregroundStyle(UniColor.secondary)
                        .disabled(store.isSending)
                }.padding(.leading, 16).padding(.trailing, 6)
                    .transition(reduced ? .identity : .incomingDraft)
            }
            if let target = store.replyToId {
                HStack(spacing:8) {
                    ChatReplyLine(peer:store.selected?.peer.nickname ?? "同学",original:store.parent(target),composing:true) {
                        open(target)
                    }
                    Button { store.quote(nil) } label: {
                        UniBarGlyph(.clear).foregroundStyle(UniColor.secondary).frame(width:44,height:44).contentShape(Rectangle())
                    }.accessibilityLabel("取消引用").disabled(store.isSending)
                }
                .padding(.leading,14).padding(.trailing,6)
                .transition(reduced ? .identity : .incomingDraft)
            }
            if store.confirmRestoredText {
                HStack(spacing:8) {
                    Text("仅恢复了文字，请用加号重新选择附件。").font(.footnote).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    Button("只发文字") { store.attach(nil) }.font(.subheadline.weight(.medium))
                        .fixedSize().frame(minHeight:44)
                }.padding(.horizontal,16)
            }
            ChatEntry(text:text,file:store.draftFile,
                      focus:$typing,sending:store.isSending,valid:store.canSend,receipt:store.composerReceipt,limit:1000,
                      menuTitle:"照片与文件",attach:{ file in
                if viewer == TeamViewer(auth), conversation == store.selected?.id { store.attach(file) }
            },send:{ send(to: conversation, viewer: viewer) }) {
                EmptyView()
            }
            .disabled(store.priceReview != nil)
        }.padding(.vertical,6).background(UniColor.surface)
            .animation(reduced ? nil : UniMotion.transition, value:store.replyToId)
            .animation(reduced ? nil : UniMotion.transition, value:store.draftSource?.id)
            .animation(reduced ? nil : UniMotion.change,value:store.priceReview?.id)
            .onChange(of:store.priceReview?.id) { _, change in if change != nil { typing = false } }
            .onChange(of:store.replyFocus) { _,_ in typing = true }
    }
}
