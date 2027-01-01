import SwiftUI
import UniPOCore
import UniPOUI

extension WallCard {
    var insetTone: UniInsetAccent {
        guard active else { return .neutral }
        switch kind {
        case "BUDDY": return .rose
        case "FOUND": return .peach
        case "LOST": return .aqua
        default: return .graphite
        }
    }

    var itemSymbol: String {
        switch category {
        case "校园卡", "证件": return "person.text.rectangle.fill"
        case "钥匙": return "key.fill"
        case "数码": return "headphones"
        case "书本": return "book.closed.fill"
        case "衣物": return "tshirt.fill"
        case "生活用品": return "bag.fill"
        default: return kind == "LOST" ? "magnifyingglass" : "shippingbox.fill"
        }
    }
}

struct WallStateBadge: View {
    let wall: WallCard
    var member: String? = nil
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 5) {
            if wall.state == "SOLVED" {
                Image(systemName: "checkmark").font(.caption2.bold()).accessibilityHidden(true)
            } else if wall.active {
                Circle().fill(wall.insetTone.bright).frame(width: 6, height: 6).accessibilityHidden(true)
            }
            Text(wall.label(member: member))
                .font(.caption.weight(.semibold)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(wall.insetTone.ink)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(wall.insetTone.bright.opacity(contrast == .increased ? 0.04 : 0.10), in: Capsule())
    }
}

struct WallPostSummary: View {
    let wall: WallCard
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let stacked = size >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 6))
        let note = [wall.kind == "BUDDY" ? wall.timestamp : wall.category ?? "", wall.place ?? ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        layout {
            HStack(spacing: 8) {
                if !size.isAccessibilitySize {
                    UniInsetIcon(wall.kind == "BUDDY" ? "calendar" : wall.itemSymbol,
                                 accent: wall.insetTone, size: 29)
                }
                Text(note).font(.footnote.weight(.medium)).foregroundStyle(UniColor.inkSoft)
                    .lineLimit(stacked ? nil : 1).frame(maxWidth: .infinity, alignment: .leading)
            }
            WallStateBadge(wall: wall).layoutPriority(1)
        }
        .padding(.vertical, 6).padding(.horizontal, 9)
        .uniInsetCard(wall.insetTone, radius: 16)
        .padding(.top, 4).padding(.bottom, 1)
    }
}

struct AnswerStatus: View {
    let wall: WallCard
    let mine: Bool
    let accepted: String?
    let busy: Bool
    let go: (String) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                     : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 9) {
            layout {
                HStack(spacing: 10) {
                    if !size.isAccessibilitySize {
                        UniInsetIcon(wall.active ? "questionmark.bubble.fill" : "checkmark.circle.fill",
                                     accent: wall.state == "SOLVED" ? .aqua : wall.insetTone, size: 40)
                    }
                    Text(accepted.map { "已采纳 · \($0)的回答" } ?? wall.label())
                        .font(.subheadline.weight(.semibold)).foregroundStyle(UniColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if mine {
                    Button(wall.active ? "标记解决" : "重新开放") { go(wall.active ? "SOLVE" : "REOPEN") }
                        .buttonStyle(UniAction()).disabled(busy)
                        .accessibilityIdentifier("wall.question.status")
                } else if wall.active {
                    Button("写回答") { go("WRITE") }
                        .buttonStyle(UniAction(primary: true))
                        .accessibilityIdentifier("wall.question.answer")
                }
            }
            if mine && wall.active {
                Text("可从评论中采纳一条有用的回答，或直接标记解决。")
                    .font(.footnote).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).uniInsetCard(wall.insetTone)
    }
}

/// A stylized pair of blank cards, with no real name or credential information.
private struct LostItemArt: View {
    let wall: WallCard

    var body: some View {
        if wall.category == "校园卡" || wall.category == "证件" {
            let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
            ZStack {
                tile.fill(wall.insetTone.highlight).frame(width: 44, height: 32)
                    .rotationEffect(.degrees(-12)).offset(x: -3, y: -4)
                HStack(spacing: 4) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 15))
                    VStack(alignment: .leading, spacing: 3) {
                        Capsule().frame(width: 12, height: 2.5)
                        Capsule().frame(width: 8, height: 2).opacity(0.8)
                    }
                }
                .foregroundStyle(Color.white)
                .frame(width: 47, height: 32)
                .background(wall.insetTone.illustration, in: tile)
                .overlay { tile.strokeBorder(Color.white.opacity(0.55), lineWidth: 1) }
                .shadow(color: wall.insetTone.bright.opacity(0.28), radius: 3.5, y: 3)
                .rotationEffect(.degrees(7)).offset(x: 2, y: 3)
            }
            .frame(width: 56, height: 48)
            .accessibilityHidden(true)
        } else {
            UniInsetIcon(wall.itemSymbol, accent: wall.insetTone, size: 46)
        }
    }
}

struct LostItemStatus: View {
    let wall: WallCard
    let mine: Bool
    let busy: Bool
    let go: (String) -> Void
    @Environment(\.dynamicTypeSize) private var size
    @State private var match = false
    private var lost: Bool { wall.kind == "LOST" }
    private var stacked: Bool { size >= .xxLarge }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            heading
            facts
            if wall.active {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark.shield").foregroundStyle(wall.insetTone.ink)
                        .accessibilityHidden(true)
                    Text("请私信核对独有特征，约在保卫处或值班室交接。勿转账或发送证件照。")
                        .foregroundStyle(UniColor.secondary).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }.font(.footnote)
            }
            if mine || wall.active { actions }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .uniInsetCard(wall.insetTone, radius: 24)
        .fullScreenCover(isPresented: $match) {
            SchoolSheet { CampusGate { HelpDesk(kind: lost ? "FOUND" : "LOST", category: wall.category ?? "") } }
        }
    }

    private var heading: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 12) {
                if !size.isAccessibilitySize { LostItemArt(wall: wall) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(lost ? "寻物启事" : "拾物招领")
                        .font(.caption.weight(.semibold)).foregroundStyle(wall.insetTone.ink)
                    if let category = wall.category, !category.isEmpty {
                        Text(category).font(.headline).foregroundStyle(UniColor.ink)
                    }
                }.accessibilityElement(children: .combine)
            }.frame(maxWidth: .infinity, alignment: .leading)
            WallStateBadge(wall: wall).layoutPriority(1)
        }
    }

    private var facts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { fields }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 7) { fields }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var fields: some View {
        if let place = wall.place, !place.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "mappin").foregroundStyle(wall.insetTone.ink).accessibilityHidden(true)
                Text(place).foregroundStyle(UniColor.ink)
            }.font(.subheadline.weight(.medium))
        }
        if !wall.timestamp.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "clock").accessibilityHidden(true)
                Text(wall.timestamp + " 左右").monospacedDigit()
            }.font(.footnote).foregroundStyle(UniColor.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        if mine {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
                                 : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button(wall.active ? (lost ? "标记找回" : "标记归还") : "重新开放") {
                    go(wall.active ? "SOLVE" : "REOPEN")
                }.disabled(busy).buttonStyle(UniAction(primary: true))
                if wall.active {
                    Button("结束") { go("CLOSE") }.buttonStyle(UniAction()).disabled(busy)
                }
            }
            if wall.active { related }
        } else if wall.active {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                 : AnyLayout(HStackLayout(spacing: 16))
            layout {
                Button {
                    go("CHAT")
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "paperplane.fill").font(.footnote).accessibilityHidden(true)
                        Text(lost ? "提供线索" : "私信认领")
                    }
                    .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(UniAction(primary: true))
                .accessibilityIdentifier("wall.item.chat")
                related
            }
        }
    }

    private var related: some View {
        Button { match = true } label: {
            HStack(spacing: 4) {
                Text(lost ? "看看同类招领" : "看看同类寻物")
                Image(systemName: "chevron.forward").font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(UniColor.inkSoft)
            .fixedSize(horizontal: !stacked, vertical: true)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton())
        .accessibilityIdentifier("wall.item.related")
    }
}

struct WallChoice: Identifiable {
    let id = UUID()
    let action: String
    let version: Int
    var comment: Int64?
    var label: String {
        switch action {
        case "REOPEN": return "重新开放这条互助？"
        case "CLOSE": return "结束这条互助？"
        case "ACCEPT": return "采纳这条回答？"
        default: return "确认问题已经解决？"
        }
    }
    var message: String {
        switch action {
        case "REOPEN": return "原有评论会保留，之前的采纳标记将取消。"
        case "ACCEPT": return "这条回答会置顶，回答者也会收到通知。"
        default: return "这条内容将移出进行中的互助，可以从我的发布中重新开放。"
        }
    }
}
