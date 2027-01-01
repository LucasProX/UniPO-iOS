import SwiftUI
import PhotosUI
import UniPOCore
import UniPOUI

private extension String {
    var strip: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct MarketEditor: View {
    let item: MarketItem?
    let ownSheet: Bool
    let requestedVersion: String?
    let saved: (MarketItem) -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MarketDraft
    @State private var baseline: MarketDraft?
    @State private var lastAskingPrice: String?
    @State private var selection = [PhotosPickerItem]()
    @State private var busy = false
    @State private var sendingPhotos = false
    @State private var prompt = false
    @State private var confirming = false
    @State private var discard = false
    @State private var editingVersion: Int?
    @State private var loaded = false
    @State private var recovered = false
    @State private var error: String?
    @State private var page: CampusEditorSession?
    @State private var storedVersion: String?
    @State private var unusable = false

    init(item: MarketItem? = nil, ownSheet: Bool = false, requestedVersion:String? = nil,
         saved: @escaping (MarketItem) -> Void = { _ in }) {
        self.item = item
        self.ownSheet = ownSheet
        self.requestedVersion = requestedVersion
        self.saved = saved
        _draft = State(initialValue: MarketDraft(item))
        _editingVersion = State(initialValue:item?.version)
    }

    private var active: Bool {
        loaded && !unusable && page?.isActive(page,in:auth) == true
    }
    private var changed: Bool {
        guard active else { return false }
        if let item { return !draft.unchanged(from:item) }
        guard let baseline else { return false }
        // Uploading a photo can fill its remote ID before a later upload
        // fails. Only edits to the user's photo selection or order count.
        guard draft.images.map(\.id) == baseline.images.map(\.id) else { return true }
        var input = draft
        input.images = baseline.images
        return input != baseline
    }
    private var protectsExit: Bool { busy || changed }
    private var canSubmit: Bool {
        guard active, draft.warning == nil, editingVersion == item?.version else { return false }
        guard let item else { return true }
        return item.editable && item.seller.id == page?.space.owner && changed
    }

    private var isGift: Binding<Bool> {
        Binding(get: { CampusMoney.cents(draft.price) == 0 }, set: { value in
            if value {
                if CampusMoney.cents(draft.price) != 0 { lastAskingPrice = draft.price }
                draft.price = "0"
            } else {
                draft.price = lastAskingPrice ?? ""
                lastAskingPrice = nil
            }
        })
    }

    private var listingDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            if recovered {
                HStack {
                    Label("已恢复本机草稿", systemImage: "doc.badge.clock")
                        .foregroundStyle(UniColor.secondary)
                    Spacer()
                    Button("清空", role: .destructive) { prompt = true }
                        .frame(minHeight: 44)
                }.font(.footnote)
            }
            TextField("物品名称", text: $draft.title,
                      prompt: Text("想转给同学什么？").foregroundColor(UniColor.tertiary), axis: .vertical)
                .font(.title3.weight(.semibold)).lineLimit(1...3)
                .frame(minHeight: 36)
                .accessibilityIdentifier("market.editor.title")
            UniWritingMeter("名称", text: draft.title, limit: 80, quiet: true)
                .frame(maxWidth: .infinity, alignment: .trailing)
            TextField("物品描述", text: $draft.detail,
                      prompt: Text("说说用了多久、成色和配件，有瑕疵也写清楚").foregroundColor(UniColor.tertiary), axis: .vertical)
                .font(.body).lineLimit(3...10).frame(minHeight: 70, alignment: .topLeading)
                .accessibilityLabel("物品描述")
            if !draft.detail.isEmpty {
                UniWritingMeter("描述", text: draft.detail, limit: 1800)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if draft.images.isEmpty {
                PhotosPicker(selection: $selection, maxSelectionCount: 9,
                             selectionBehavior: .ordered, matching: .images) {
                    HStack(spacing: 12) {
                        Image(systemName: "camera")
                            .font(.title3.weight(.medium)).foregroundStyle(UniColor.link)
                            .frame(width: 48, height: 48)
                            .background(UniColor.link.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("添加实物照片").font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink)
                            Text("第一张作封面，最多 9 张").font(.footnote).foregroundStyle(UniColor.secondary)
                        }
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.footnote.weight(.medium))
                            .foregroundStyle(UniColor.tertiary)
                    }
                    .padding(.vertical, 5).contentShape(Rectangle())
                }
                .buttonStyle(TactileButton()).accessibilityLabel("添加物品照片")
                .accessibilityHint("第一张作封面，最多九张")
            } else { imageTray }
        }
        .padding(16).uniGroupedSurface()
    }

    private var terms: some View {
        VStack(alignment: .leading, spacing: 0) {
            amount("转让价", text: $draft.price, placeholder: "请输入价格")
            if let item, let price = CampusMoney.cents(draft.price), price != item.priceCents {
                Text("当前售价 \(CampusMoney.price(item.priceCents))  →  \(CampusMoney.price(price))")
                    .font(.footnote).foregroundStyle(ExchangeColor.coral).padding(.bottom, 7)
            }
            UniInsetRule()
            amount("原价", text: $draft.original, placeholder: "选填")
            UniInsetRule()
            Toggle("免费赠送", isOn: isGift)
                .font(.body).frame(minHeight: 52)
                .accessibilityIdentifier("market.editor.gift")
        }
        .padding(.horizontal, 16).padding(.vertical, 3).uniGroupedSurface()
    }

    private var attributes: some View {
        VStack(alignment: .leading, spacing: 0) {
            UniSelectionField("分类", selection: $draft.category, values: MarketItem.categories, inline: true) { $0 }
            UniInsetRule()
            UniSelectionField("成色", selection: $draft.condition, values: MarketItem.conditions, inline: true) { $0 }
            if draft.hasPreviousLocation {
                UniInsetRule()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("原有地点").font(.caption).foregroundStyle(UniColor.secondary)
                        Text(draft.publishedLocation).font(.subheadline).foregroundStyle(UniColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button("移除") { draft.location = "" }
                        .buttonStyle(UniAction()).accessibilityLabel("移除原有地点")
                }.padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 3).uniGroupedSurface()
    }

    @State private var publication: SentPublication?

    var body: some View {
        if let publication { PublicationLanding(receipt: publication, host: ownSheet ? .standalone : .pushed) }
        else { editorPage }
    }

    private var editorPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                listingDetails
                terms
                attributes
                Label("请遮住照片里的证件和联系方式。感兴趣的同学可以通过私信联系你。",
                      systemImage: "shield")
                    .font(.footnote).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            }.padding(14)
        }
        .background(UniColor.paper)
        .disabled(busy || !active)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(item == nil ? "卖闲置" : "编辑物品").navigationBarTitleDisplayMode(.inline)
        .managesSchoolClose(ownSheet || protectsExit)
        .interactiveDismissDisabled(protectsExit)
        .uniBackProtected(protectsExit)
        .toolbar {
            if ownSheet || protectsExit {
                UniTopItem(placement: .cancellationAction) {
                    Button("取消") {
                        guard !busy else { return }
                        if changed { discard = true } else { dismiss() }
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("market.editor.cancel")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if sendingPhotos && active {
                    UniPhotoTransfer(ready: draft.images.filter { $0.uploaded != nil }.count,
                                     total: draft.images.count)
                }
                if let error {
                    Text(error).foregroundStyle(UniColor.danger).font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !loaded {
                    Text("正在读取物品信息…").foregroundStyle(.secondary).font(.caption)
                } else if editingVersion != item?.version {
                    Text("物品已更新，请重新打开编辑页核对。").foregroundStyle(UniColor.danger).font(.caption)
                } else if let warning = draft.warning { Text(warning).foregroundStyle(.secondary).font(.caption) }
                HStack(spacing: 14) {
                    if item == nil {
                        Button("存草稿") { Task { await saveDraft() } }
                            .padding(.horizontal, 7).frame(minHeight: 44)
                            .disabled(!changed)
                            .accessibilityIdentifier("market.editor.save")
                    }
                    Button { if item != nil { confirming=true } else { Task { await submit() } } } label: {
                        HStack(spacing: 8) {
                            if busy { UniBusy().tint(UniColor.actionInk).accessibilityHidden(true) }
                            Text(busy ? "正在处理…" : item == nil ? "发布物品" : "保存修改")
                                .uniFont(16, weight: .semibold)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 10)
                        .foregroundStyle(UniColor.actionInk).frame(maxWidth: .infinity, minHeight: 46)
                        .background(ExchangeColor.night, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }.buttonStyle(TactileButton(preserveBusyLabel: busy)).disabled(!canSubmit)
                    .accessibilityIdentifier("market.editor.submit")
                }
            }.disabled(busy || !active).padding(.horizontal, 17).padding(.vertical, 9).background(UniColor.surface)
        }
        .task { await recover() }
        .onChange(of: auth.authenticationRevision) { _,_ in closeForIdentityChange() }
        .onChange(of: auth.profile?.schoolId) { _,_ in closeForIdentityChange() }
        .onDisappear { page = nil; loaded = false; busy = false }
        .onChange(of: selection) { _, batch in if !batch.isEmpty { Task { await pick(batch) } } }
        .uniConfirmationDialog(item == nil ? "要保存这次修改吗？" : "丢弃未保存的修改？",
                            isPresented:$discard,titleVisibility:.visible) {
            if item == nil {
                Button("保存草稿并退出") { Task { await saveDraft() } }
            }
            Button(item == nil ? "放弃本次修改" : "丢弃修改",role:.destructive) {
                guard !busy else { return }
                dismiss()
            }
            Button("继续编辑",role:.cancel) {}
        } message: {
            if item == nil, storedVersion != nil {
                Text("放弃本次修改后，之前保存的草稿和照片仍会保留。")
            }
        }
        .uniConfirmationDialog("保存这次修改？",isPresented:$confirming,titleVisibility:.visible) {
            Button("保存修改") { Task { await submit() } }
            Button("继续编辑",role:.cancel) {}
        } message: {
            if let item, let amount = CampusMoney.cents(draft.price) { Text(item.editNotice(price:amount)) }
        }
        .uniConfirmationDialog("清空当前草稿及本机保存的照片？", isPresented: $prompt, titleVisibility: .visible) {
            Button("清空草稿", role: .destructive) {
                Task { await discardDraft() }
            }
        }
    }

    private func amount(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(title)
                .layoutPriority(1)
            Spacer(minLength: 6)
            HStack(spacing: 4) {
                TextField(title, text: text, prompt: Text(placeholder).foregroundColor(UniColor.tertiary))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.decimalPad).font(.body.monospacedDigit().weight(.medium))
                    .accessibilityLabel(title)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 160)
                if !text.wrappedValue.isEmpty {
                    Text("元").font(.subheadline).foregroundStyle(UniColor.secondary).accessibilityHidden(true)
                    UniAmountStatus(text.wrappedValue)
                }
            }
        }.frame(minHeight: 51)
    }

    private func editImage(_ change: PhotoListEdit, slot: MarketDraft.ImageSlot) {
        guard active, !busy else { return }
        change.apply(to: &draft.images, id: slot.id)
    }

    private var imageTray: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 86, maximum: 140), spacing: 8)], spacing: 8) {
            ForEach(Array(draft.images.enumerated()), id: \.element.id) { index, slot in
                UniMenu {
                    if index > 0 {
                        UniMenuOption("设为封面", systemImage: "photo") { editImage(.cover, slot: slot) }
                        UniMenuOption("前移", systemImage: "arrow.left") { editImage(.earlier, slot: slot) }
                    }
                    if index + 1 < draft.images.count {
                        UniMenuOption("后移", systemImage: "arrow.right") { editImage(.later, slot: slot) }
                    }
                    UniMenuOption("移除图片", systemImage: "trash", role: .destructive) {
                        editImage(.remove, slot: slot)
                    }
                } label: {
                    UniColor.paper.aspectRatio(1, contentMode: .fit)
                        .overlay {
                            if let data = slot.jpeg, let ui = UIImage(data: data) { Image(uiImage: ui).resizable().scaledToFill() }
                            else if let id = slot.uploaded { CampusPhotoView(id: id) }
                        }
                        .overlay(alignment: .bottomLeading) {
                            if index == 0 {
                                Text("封面").font(.caption2.bold()).foregroundStyle(.white)
                                    .padding(5).background(.black.opacity(0.56), in: Capsule()).padding(6)
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 12))
                }.accessibilityLabel("第 \(index + 1) 张，排序或删除")
            }
            if draft.images.count < 9 {
                PhotosPicker(selection: $selection, maxSelectionCount: 9 - draft.images.count,
                             selectionBehavior: .ordered, matching: .images) {
                    UniColor.paper.aspectRatio(1, contentMode: .fit)
                        .overlay {
                            VStack(spacing: 8) {
                                Image(systemName: "camera").font(.title2)
                                Text("\(draft.images.count)/9").font(.caption)
                            }.foregroundStyle(.secondary)
                        }.clipShape(RoundedRectangle(cornerRadius: 12))
                }.accessibilityLabel("添加物品照片")
            }
        }
    }

    private func closeForIdentityChange() {
        guard page != nil else { return }
        page = nil
        sendingPhotos = false
        draft = MarketDraft(nil)
        baseline = nil
        lastAskingPrice = nil
        selection = []
        storedVersion = nil
        discard = false
        confirming = false
        prompt = false
        dismiss()
    }

    private func pick(_ batch: [PhotosPickerItem]) async {
        guard !busy, active, let ticket = page else { return }
        busy = true
        error = nil
        defer {
            if ticket.isActive(page,in:auth) { busy = false; selection = [] }
        }
        for media in batch.prefix(9 - draft.images.count) {
            do {
                guard let data = try await media.loadTransferable(type: Data.self) else { throw URLError(.badServerResponse) }
                guard ticket.isActive(page,in:auth) else { return }
                let photo = try await Task.detached(priority: .userInitiated) { try CampusJPEG.encode(data) }.value
                guard ticket.isActive(page,in:auth) else { return }
                if !draft.images.contains(where: { $0.jpeg == photo }) { draft.images.append(.init(jpeg: photo)) }
            } catch {
                guard ticket.isActive(page,in:auth) else { return }
                self.error = "有照片无法读取，请检查图片。"
            }
        }
    }

    private func recover() async {
        guard page == nil, !loaded else { return }
        guard let ticket = CampusEditorSession(auth) else { dismiss(); return }
        if let item, !item.editable || item.seller.id != ticket.space.owner { dismiss(); return }
        page = ticket
        defer { if ticket.isActive(page,in:auth) { loaded = true } }
        guard item == nil else { return }
        do {
            let value = try await MarketDraftStore.shared.read(ticket.space)
            guard ticket.isActive(page,in:auth) else { return }
            if let requestedVersion, requestedVersion != value?.version {
                throw CocoaError(.fileWriteFileExists)
            }
            if let value {
                draft = value
                storedVersion = value.version
                recovered = true
            }
            baseline = draft
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            unusable = true
            report(error, fallback: "草稿暂时无法读取，请稍后重新打开。")
        }
    }

    private func report(_ issue: Error, fallback: String) {
        if (issue as? CocoaError)?.code == .fileWriteFileExists {
            error = "草稿已在其他页面更改，请返回并重新打开。"
        } else { error = fallback }
    }

    private func discardDraft() async {
        guard !busy, active, let ticket = page, let version = storedVersion else { return }
        busy = true
        defer { if ticket.isActive(page,in:auth) { busy = false } }
        do {
            try await MarketDraftStore.shared.remove(ticket.space,version:version)
            guard ticket.isActive(page,in:auth) else { return }
            recovered = false
            storedVersion = nil
            lastAskingPrice = nil
            let empty = MarketDraft(nil)
            draft = empty
            baseline = empty
            error = nil
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            report(error,fallback:"草稿未清空，请稍后重试。")
        }
    }

    private func saveDraft() async {
        guard item == nil, changed, !busy, let ticket = page else { return }
        busy = true
        defer { if ticket.isActive(page,in:auth) { busy = false } }
        do {
            let stored = try await MarketDraftStore.shared.save(draft,in:ticket.space,previous:storedVersion)
            guard ticket.isActive(page,in:auth) else { return }
            draft = stored
            baseline = stored
            storedVersion = stored.version
            dismiss()
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            report(error,fallback:"草稿保存失败，请检查本机空间。")
        }
    }

    private func submit() async {
        guard !busy, canSubmit, let ticket = page, let value = CampusMoney.cents(draft.price) else { return }
        busy = true
        error = nil
        sendingPhotos = draft.images.contains { $0.uploaded == nil }
        defer { if ticket.isActive(page,in:auth) { busy = false; sendingPhotos = false } }
        do {
            var current = draft
            for n in current.images.indices where current.images[n].uploaded == nil {
                guard let bytes = current.images[n].jpeg else { throw URLError(.cannotDecodeContentData) }
                let image = try await APIClient.shared.uploadImage(data:bytes,purpose:"market",expectedRevision:ticket.revision)
                guard ticket.isActive(page,in:auth) else { return }
                guard image.id > 0 else { throw URLError(.cannotParseResponse) }
                current.images[n].uploaded = image.id
                draft = current
            }
            if item == nil {
                current = try await MarketDraftStore.shared.save(current,in:ticket.space,previous:storedVersion)
                guard ticket.isActive(page,in:auth) else { return }
                draft = current
                baseline = current
                storedVersion = current.version
            }
            let savedItem = try await APIClient.shared.saveMarketItem(item, title:current.title.strip,
                description:current.detail.strip, category:current.category, condition:current.condition,
                priceCents:value, originalPriceCents:CampusMoney.cents(current.original), handover:current.handover,
                location:current.publishedLocation, images:current.images.compactMap(\.uploaded), requestKey:current.key,
                expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            guard savedItem.id > 0, savedItem.mine, savedItem.seller.id == ticket.space.owner,
                  item == nil || item?.id == savedItem.id else {
                throw ToolIssue("还无法确认保存结果，请返回「我的闲置」核对。")
            }
            if item == nil { try? await MarketDraftStore.shared.remove(ticket.space,version:current.version) }
            guard ticket.isActive(page,in:auth) else { return }
            saved(savedItem)
            NotificationCenter.default.post(name: .marketChanged, object: savedItem.id)
            if item == nil { publication = SentPublication(.market(savedItem.id), in: auth) }
            else { dismiss() }
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            report(error,fallback:error.localizedDescription)
        }
    }
}
