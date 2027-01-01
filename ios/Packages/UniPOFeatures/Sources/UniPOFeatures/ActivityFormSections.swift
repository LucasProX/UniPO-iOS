import SwiftUI
import PhotosUI
import UIKit
import UniPOCore
import UniPOUI

/// 编辑器中只生成本地预览，取消选择与移除旧图分开。由发布和保存动作负责上传。
struct ActivityCoverPicker: View {
    let draft: ActivityCoverDraft
    let category: String
    var displayPermitted = true
    @Environment(AuthStore.self) private var auth
    @State private var item: PhotosPickerItem?
    @State private var preview = false
    @State private var problem: String?
    @State private var reading: Task<Void, Never>?
    @State private var token: UUID?
    private var hasPhoto: Bool { draft.jpeg != nil || draft.displayedURL != nil }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                if hasPhoto {
                    Button { preview = true } label: {
                        Color.clear.aspectRatio(1.94, contentMode: .fit)
                            .overlay {
                                if let jpeg = draft.jpeg, let image = UIImage(data: jpeg) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    ActivityImage(category: category, source: draft.displayedURL)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: UniRadius.tile, style: .continuous))
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .foregroundStyle(.white).frame(width: 34, height: 34)
                                    .background(.black.opacity(0.5), in: Circle()).padding(10)
                            }
                    }
                    .accessibilityLabel("预览完整封面")
                    .buttonStyle(TactileButton(scale: 0.986))
                    .disabled(draft.preparing)
                } else {
                    HStack(spacing: 14) {
                        ActivityArtwork(category: category)
                            .frame(width: 60, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(draft.removing ? "将移除原封面" : "活动封面")
                                .uniFont(17, weight: .semibold).foregroundStyle(UniColor.ink)
                            Text("未选照片时展示分类插画")
                                .uniFont(13).foregroundStyle(UniColor.secondary)
                        }
                    }
                }
                if draft.preparing {
                    HStack {
                        UniBusy("正在读取照片")
                        Spacer()
                        Button("取消") { cancelReading() }.buttonStyle(.borderless)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) { actions }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 2) { actions }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(UniColor.danger) }
            }
            .padding(.vertical, 3)
            .onChange(of: item) { _, choice in
                guard let choice else { return }
                begin(choice)
            }
            .onChange(of: TeamViewer(auth)) { _, _ in
                preview = false
                cancelReading()
            }
            .onChange(of:displayPermitted) { _,allowed in if !allowed { preview = false } }
            .fullScreenCover(isPresented: $preview) {
                if !displayPermitted {
                    Color.black.ignoresSafeArea()
                } else if let data = draft.jpeg, let image = UIImage(data: data) {
                    ZStack(alignment: .topTrailing) {
                        Color.black.ignoresSafeArea()
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Button { preview = false } label: {
                            Image(systemName: "xmark").font(.headline)
                                .frame(width: 44, height: 44).background(.black.opacity(0.6), in: Circle())
                        }
                        .foregroundStyle(.white).padding(14).accessibilityLabel("关闭预览")
                    }
                } else if let source = draft.displayedURL {
                    PostImageViewer(urls: [source], index: 0)
                } else { CampusPageUnavailable("图片已移除") }
            }
        } footer: {
            if hasPhoto { Text("列表裁成横幅，详情可看原图。尽量把主视觉放在照片中央。") }
        }
    }

    @ViewBuilder private var actions: some View {
        PhotosPicker(selection: $item, matching: .images) {
            Label(hasPhoto ? "换图" : "选择照片", systemImage: "photo")
                .frame(minHeight: 44).foregroundStyle(UniColor.link)
        }
        .buttonStyle(.borderless)
        if hasPhoto {
            Button("移除", role: .destructive) { draft.remove(); problem = nil }
                .buttonStyle(.borderless).frame(minHeight: 44)
        }
        if draft.changed, draft.original != nil {
            Button("恢复原图") { draft.restore(); problem = nil }
                .buttonStyle(.borderless).frame(minHeight: 44)
        }
    }

    private func cancelReading() {
        reading?.cancel()
        token = nil
        reading = nil
        item = nil
        draft.preparing(false)
    }

    @MainActor private func begin(_ choice: PhotosPickerItem) {
        let viewer = TeamViewer(auth)
        reading?.cancel()
        let id = UUID()
        token = id
        problem = nil
        draft.preparing(true)
        reading = Task { @MainActor in
            defer {
                if token == id { draft.preparing(false); item = nil; reading = nil; token = nil }
            }
            do {
                guard let bytes = try await choice.loadTransferable(type: Data.self) else {
                    throw ProfileBackgroundImage.Failure.unsupported
                }
                try Task.checkCancellation()
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    try ProfileBackgroundImage.jpegData(from: bytes)
                }.value
                guard token == id, !Task.isCancelled, viewer == TeamViewer(auth) else { return }
                draft.replace(with: jpeg)
            } catch {
                guard token == id, !Task.isCancelled, viewer == TeamViewer(auth) else { return }
                problem = error.localizedDescription
            }
        }
    }
}

struct ActivityDateFields: View {
    @Binding var start: Date
    @Binding var end: Date
    @Binding var deadline: Date
    var creating = false

    var body: some View {
        Section {
            time("开始", $start, (creating ? min(start, Date()) : Date())...Date.distantFuture)
            time("结束", $end, start...Date.distantFuture)
            time("报名截止", $deadline, Date.distantPast...start)
        } header: {
            Label("北京时间", systemImage: "clock")
        } footer: {
            if end <= start { Text("结束时间要晚于开始时间。").foregroundStyle(UniColor.danger) }
            else if deadline > start { Text("报名截止不能晚于活动开始。").foregroundStyle(UniColor.danger) }
            else if creating, deadline <= Date() { Text("报名截止需要晚于现在。").foregroundStyle(UniColor.danger) }
            else if !creating { Text("更改活动时间或地点，会通知所有报名者。") }
        }
        .environment(\.calendar, ActivityTime.calendar)
        .environment(\.timeZone, ActivityTime.zone)
        .onChange(of: start) { _, next in
            if end <= next { end = next.addingTimeInterval(7200) }
            if deadline > next { deadline = next }
        }
    }

    private func time(_ text: String, _ selection: Binding<Date>, _ range: ClosedRange<Date>) -> some View {
        UniDateField(text, selection: selection, in: range)
    }
}

struct ActivityChangePreview: View {
    let impact: ActivityEditImpact
    var body: some View {
        if !impact.changes.isEmpty {
            Section {
                ForEach(impact.changes) { change in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(change.title).font(.caption.weight(.semibold)).foregroundStyle(UniColor.secondary)
                        Text(change.before).strikethrough().font(.subheadline)
                            .foregroundStyle(UniColor.tertiary).lineLimit(2)
                        Label(change.after, systemImage: "arrow.turn.down.right")
                            .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.ink).lineLimit(3)
                    }.padding(.vertical, 3)
                }
            } header: {
                Text("本次修改")
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    if impact.notifiesParticipants {
                        Label("将发送活动变更通知", systemImage: "bell.badge")
                    }
                    if impact.promotions > 0 {
                        Text("预计将有 \(impact.promotions) 位候补同学按顺序转正，实际以保存时的名单为准。")
                    }
                }.foregroundStyle(UniColor.warmLabel)
            }
        }
    }
}

struct ActivityReasonSheet: View {
    let title: String
    let subject: String
    let consequence: String
    let limit: Int
    @Binding var reason: String
    let submit: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @State private var submitted = false
    private var cleaned: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { (1...limit).contains(cleaned.utf16.count) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(subject).uniFont(20, weight: .bold).foregroundStyle(UniColor.ink)
                    Text(consequence).uniFont(15).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("请说明原因", text: $reason, axis: .vertical)
                        .lineLimit(3...8).padding(14)
                        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: UniRadius.button))
                    Text("\(cleaned.utf16.count) / \(limit)").monospacedDigit().font(.caption)
                        .foregroundStyle(cleaned.utf16.count > limit ? UniColor.danger : UniColor.tertiary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Button(role: .destructive) {
                        guard phase == .active, valid, !submitted else { return }
                        submitted = true
                        submit(cleaned)
                        dismiss()
                    } label: {
                        Text("确认" + title).font(.headline).foregroundStyle(.white)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(valid ? UniColor.dangerFill : UniColor.tertiary,
                                        in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
                    }
                    .buttonStyle(TactileButton(scale: 0.976)).disabled(!valid || submitted)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { UniTopItem(placement: .cancellationAction) { UniBarButton(.back) { dismiss() } } }
        }

        .privacySensitive()
        .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
    }
}
