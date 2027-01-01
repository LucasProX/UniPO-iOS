import SwiftUI
import UniPOCore
import UniPOUI

extension WallCard {
    var insetTone: UniInsetAccent {
        guard active || isItem else { return .neutral }
        switch kind {
        case "BUDDY": return .rose
        case "FOUND": return .peach
        case "LOST": return .rose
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

/// One piece of content on the wall, in a citation and on the detail page.
/// Only the stamp changes when an item is returned. A photo remains a separate tap target.
struct LostItemPanel<Gallery: View, Actions: View>: View {
    let wall: WallCard
    let title: String
    let text: String
    var compact = false
    var open: (() -> Void)? = nil
    var identifier = "wall.item"
    @ViewBuilder var gallery: () -> Gallery
    @ViewBuilder var actions: () -> Actions
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast

    private var ink: Color {
        if !wall.active { return UniColor.returnedItem }
        return wall.kind == "FOUND" ? UniColor.foundLabel : UniColor.heartCount
    }

    private var accent: Color {
        if !wall.active { return UniColor.returnedItem }
        return wall.kind == "FOUND" ? UniColor.foundItem : UniColor.heart
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 12) {
            if let open {
                Button(action: open) { summary }
                    .buttonStyle(TactileButton(scale: 0.988))
                    .accessibilityIdentifier(identifier)
                    .accessibilityHint("查看失物招领详情")
            } else {
                summary.textSelection(.enabled)
            }
            gallery()
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 13 : 16)
        .uniInsetCard(.neutral, radius: compact ? 19 : 23)
        .padding(.vertical, 3)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                Text(verbatim: title).font(compact ? .headline : .title3.weight(.bold))
                    .foregroundStyle(UniColor.ink).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    if wall.active {
                        Circle().fill(accent).frame(width: 6, height: 6)
                    } else {
                        Image(systemName: "checkmark").accessibilityHidden(true)
                    }
                    Text(wall.label())
                }
                .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(accent.opacity(contrast == .increased ? 0.04 : 0.095), in: Capsule())
                .fixedSize().id(wall.state)
                .transition(reduced ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
            }.animation(reduced ? nil : UniMotion.settle, value: wall.state)
            if !text.isEmpty && title != text {
                Text(verbatim: text).uniFont(compact ? 15 : 16).foregroundStyle(UniColor.inkSoft)
                    .lineSpacing(3).lineLimit(compact && !size.isAccessibilitySize ? 4 : nil)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 13) { facts }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 5) { facts }
            }
            .font(.footnote).foregroundStyle(UniColor.secondary)
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth:.infinity, alignment: .leading).contentShape(Rectangle())
    }

    @ViewBuilder private var facts: some View {
        if let place = wall.place, !place.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "mappin").accessibilityHidden(true)
                Text(place).fontWeight(.medium)
            }
        }
        if !wall.timestamp.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "clock").accessibilityHidden(true)
                Text(wall.timestamp + " 左右").monospacedDigit()
            }
        }
    }
}

struct LostItemStatus: View {
    let wall: WallCard
    let mine: Bool
    let busy: Bool
    let go: (String) -> Void
    @Environment(\.dynamicTypeSize) private var size
    private var lost: Bool { wall.kind == "LOST" }
    private var stacked: Bool { size >= .xxLarge }

    var body: some View {
        if mine || wall.active { actions }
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
        UniNavigationLink {
            CampusGate {
                HelpDesk(kind: lost ? "FOUND" : "LOST")
            }
            .toolbar(.hidden, for: .tabBar)
        } label: {
            HStack(spacing: 4) {
                Text(lost ? "看看招领" : "看看寻物")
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
