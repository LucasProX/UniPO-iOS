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
    @State private var selection = [PhotosPickerItem]()
    @State private var busy = false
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

    private var changed: Bool { item.map { !draft.unchanged(from:$0) } ?? true }
    private var active: Bool {
        loaded && !unusable && page?.isActive(page,in:auth) == true
    }
    private var canSubmit: Bool { active && draft.warning == nil && changed && editingVersion == item?.version }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                if recovered {
                    HStack {
                        Label("已恢复本机草稿", systemImage: "doc.badge.clock")
                        Spacer()
                        Button("清空", role: .destructive) { prompt = true }
                    }.font(.footnote)
                }
                TextField("想转给同学什么？", text: $draft.title, axis: .vertical)
                    .font(.title3.weight(.semibold)).lineLimit(1...3)
                TextField("描述入手时间、使用感受、瑕疵和随附配件…", text: $draft.detail, axis: .vertical)
                    .font(.body).lineLimit(3...10).frame(minHeight: 86, alignment: .topLeading)
                imageTray
                Divider()
                Group {
                    amount("转让价", text: $draft.price, placeholder: "填 0 即为赠送")
                    if let item, let price = CampusMoney.cents(draft.price), price != item.priceCents {
                        Text("当前售价 \(CampusMoney.price(item.priceCents))  →  \(CampusMoney.price(price))")
                            .font(.footnote.weight(.medium)).foregroundStyle(ExchangeColor.coral)
                    }
                    amount("原价", text: $draft.original, placeholder: "选填")
                    Toggle("免费赠送", isOn: Binding(get: { CampusMoney.cents(draft.price) == 0 },
                                                   set: { draft.price = $0 ? "0" : "" })).tint(ExchangeColor.coral)
                    Divider()
                    UniSelectionField("分类", selection: $draft.category, values: MarketItem.categories, inline: true) { $0 }
                    UniSelectionField("成色", selection: $draft.condition, values: MarketItem.conditions, inline: true) { $0 }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("交接").uniFont(15, weight: .medium).foregroundStyle(UniColor.ink)
                        UniChoiceBar("交接", selection: $draft.handover, values: MarketItem.handovers) { $0 }
                    }
                    TextField("交接地点，如图书馆一楼大厅", text: $draft.location)
                        .padding(12).background(UniColor.paper, in: RoundedRectangle(cornerRadius: 12))
                }
                Text("照片会在发布时上传。请勿展示证件、联系方式或宿舍门牌。面交前请勿收取定金。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(UniColor.danger).font(.callout) }
            }.padding(19)
        }
        .disabled(busy || !active)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(item == nil ? "卖闲置" : "编辑物品").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(busy || (item != nil && changed))
        .toolbar {
            if ownSheet {
                UniTopItem(placement: .cancellationAction) {
                    Button("取消") { if item != nil && changed { discard = true } else { dismiss() } }.disabled(busy)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if editingVersion != item?.version {
                    Text("物品已更新，请重新打开编辑页核对。").foregroundStyle(UniColor.danger).font(.caption)
                } else if let warning = draft.warning { Text(warning).foregroundStyle(.secondary).font(.caption) }
                else if changed && item?.status == "LISTED" {
                    Text("保存会取消未确认的预约。").font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    if item == nil { Button("存草稿") { Task { await saveDraft() } }.padding(.horizontal, 7) }
                    Button { if item != nil { confirming=true } else { Task { await submit() } } } label: {
                        HStack(spacing: 8) {
                            if busy { UniBusy().tint(.white).accessibilityHidden(true) }
                            Text(busy ? "正在处理…" : item == nil ? "发布物品" : "保存修改")
                                .uniFont(16, weight: .semibold)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 10)
                        .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 46)
                        .background(ExchangeColor.night, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }.buttonStyle(TactileButton(preserveBusyLabel: busy)).disabled(!canSubmit)
                }
            }.disabled(busy || !active).padding(.horizontal, 17).padding(.vertical, 9).background(UniColor.surface)
        }
        .task { await recover() }
        .onChange(of: auth.authenticationRevision) { _,_ in closeForIdentityChange() }
        .onChange(of: auth.profile?.schoolId) { _,_ in closeForIdentityChange() }
        .onDisappear { page = nil; loaded = false; busy = false }
        .onChange(of: selection) { _, batch in if !batch.isEmpty { Task { await pick(batch) } } }
        .confirmationDialog("丢弃未保存的修改？",isPresented:$discard,titleVisibility:.visible) {
            Button("丢弃修改",role:.destructive) { dismiss() }
            Button("继续编辑",role:.cancel) {}
        }
        .confirmationDialog("保存这次修改？",isPresented:$confirming,titleVisibility:.visible) {
            Button("保存修改") { Task { await submit() } }
            Button("继续编辑",role:.cancel) {}
        } message: {
            if let item, let amount = CampusMoney.cents(draft.price) { Text(item.editNotice(price:amount)) }
        }
        .confirmationDialog("清空当前草稿及本机保存的照片？", isPresented: $prompt, titleVisibility: .visible) {
            Button("清空草稿", role: .destructive) {
                Task { await discardDraft() }
            }
        }
    }

    private func amount(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("¥").font(.headline)
            TextField(placeholder, text: text).multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad).font(.headline.monospacedDigit())
        }.frame(minHeight: 31)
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
        draft = MarketDraft(nil)
        selection = []
        storedVersion = nil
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
            draft = MarketDraft(nil)
            error = nil
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            report(error,fallback:"草稿未清空，请稍后重试。")
        }
    }

    private func saveDraft() async {
        guard item == nil, active, !busy, let ticket = page else { return }
        busy = true
        defer { if ticket.isActive(page,in:auth) { busy = false } }
        do {
            _ = try await MarketDraftStore.shared.save(draft,in:ticket.space,previous:storedVersion)
            guard ticket.isActive(page,in:auth) else { return }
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
        defer { if ticket.isActive(page,in:auth) { busy = false } }
        do {
            var current = draft
            for n in current.images.indices where current.images[n].uploaded == nil {
                guard let bytes = current.images[n].jpeg else { throw URLError(.cannotDecodeContentData) }
                let image = try await APIClient.shared.uploadImage(data:bytes,purpose:"market",expectedRevision:ticket.revision)
                guard ticket.isActive(page,in:auth) else { return }
                current.images[n].uploaded = image.id
                draft = current
            }
            if item == nil {
                current = try await MarketDraftStore.shared.save(current,in:ticket.space,previous:storedVersion)
                guard ticket.isActive(page,in:auth) else { return }
                draft = current
                storedVersion = current.version
            }
            let savedItem = try await APIClient.shared.saveMarketItem(item, title:current.title.strip,
                description:current.detail.strip, category:current.category, condition:current.condition,
                priceCents:value, originalPriceCents:CampusMoney.cents(current.original), handover:current.handover,
                location:current.location.strip, images:current.images.compactMap(\.uploaded), requestKey:current.key,
                expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            if item == nil { try? await MarketDraftStore.shared.remove(ticket.space,version:current.version) }
            guard ticket.isActive(page,in:auth) else { return }
            saved(savedItem)
            NotificationCenter.default.post(name: .marketChanged, object: savedItem.id)
            dismiss()
        } catch {
            guard ticket.isActive(page,in:auth) else { return }
            report(error,fallback:error.localizedDescription)
        }
    }
}
