import SwiftUI
import UniPOUI

struct InboxMenuSession: Identifiable {
    let id = UUID()
    let origin: CGPoint
    let owner: TeamViewer
}

struct InboxActionGlyph: View {
    let open: Bool
    var body: some View {
        UniMorphMark(open: open)
            .frame(width: 17, height: 17)
            .foregroundStyle(UniColor.link)
            .frame(width: 32, height: 32)
            .background(UniColor.link.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

/// Expand a mask, never scale the screenshot beneath it. The lens starts at
/// the actual button position (including split bars and larger Dynamic Type).
private struct InboxAperture: Shape {
    var center: CGPoint
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let dx = max(center.x, rect.width - center.x)
        let dy = max(center.y, rect.height - center.y)
        let r = 16 + hypot(dx, dy) * progress
        return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }
}

struct InboxActions: View {
    enum Pick: String, CaseIterable, Identifiable {
        case friends, followers, create, discover, invited
        var id: String { rawValue }
        var label: String {
            switch self {
            case .friends: return "同校联系人"
            case .followers: return "新关注"
            case .create: return "创建群聊"
            case .discover: return "发现校园群"
            case .invited: return "收到的邀请"
            }
        }
        var artwork: (String, UniInsetAccent) {
            switch self {
            case .friends: return ("person.crop.rectangle.fill", .graphite)
            case .followers: return ("person.badge.plus", .rose)
            case .create: return ("person.2.badge.plus", .aqua)
            case .discover: return ("safari.fill", .peach)
            case .invited: return ("envelope.fill", .sun)
            }
        }
    }

    let origin: CGPoint
    let followers: Int
    let invitations: Int
    let close: (Pick?) -> Void
    @State private var revealed = false
    @State private var closing = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var type
    @AccessibilityFocusState private var onTitle: Bool

    var body: some View {
        GeometryReader { proxy in
            let own = proxy.frame(in: .global)
            let x = origin.x - own.minX
            let y = origin.y - own.minY
            let center = CGPoint(x: x >= 22 && x <= proxy.size.width - 22 ? x : proxy.size.width - 40,
                                 y: y >= 22 && y <= 110 ? y : 23)
            VStack(spacing: 0) {
                HStack {
                    Text("联系人与群聊").uniFont(23, weight: .bold)
                        .foregroundStyle(UniColor.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($onTitle)
                        .modifier(UniEntry(index: 0, visible: revealed))
                    Spacer(minLength: 52)
                }
                .padding(.leading, 22).frame(minHeight: max(46, center.y * 2))
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(Pick.allCases.enumerated()), id: \.element) { index, pick in
                            if pick == .create {
                                Rectangle().fill(UniColor.mist).frame(height: 1)
                                    .padding(.vertical, 12).accessibilityHidden(true)
                            }
                            item(pick).modifier(UniEntry(index: index + 1, visible: revealed))
                        }
                    }
                    .frame(maxWidth: 540)
                    .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 26)
                }
            }
            .background(UniColor.surface.ignoresSafeArea())
            .overlay(alignment: .topLeading) {
                Button { finish(nil) } label: { InboxActionGlyph(open: revealed) }
                    .buttonStyle(TactileButton())
                    .accessibilityIdentifier("inbox.actions.close")
                    .accessibilityLabel("关闭菜单")
                    .position(center)
                    .frame(width: proxy.size.width, height: max(44, center.y * 2))
            }
            .clipShape(InboxAperture(center: center, progress: revealed || reduce ? 1 : 0))
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape) { finish(nil) }
        }
        .task {
            await Task.yield()
            guard !Task.isCancelled, !closing else { return }
            withAnimation(reduce ? nil : UniMotion.expand) { revealed = true }
            onTitle = true
        }
    }

    private func item(_ pick: Pick) -> some View {
        let count = pick == .followers ? followers : (pick == .invited ? invitations : 0)
        let art = pick.artwork
        return Button { finish(pick) } label: {
            HStack(spacing: 16) {
                if !type.isAccessibilitySize { UniInsetIcon(art.0, accent: art.1, size: 44) }
                Text(pick.label).uniFont(18, weight: .medium)
                    .multilineTextAlignment(.leading).foregroundStyle(UniColor.inkSoft)
                Spacer(minLength: 0)
                if count > 0 { RoomUnread(count: count) }
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(UniColor.tertiary)
            }
            .padding(.vertical, 12).frame(minHeight: 70).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.97))
        .accessibilityIdentifier("inbox.actions." + pick.id)
        .accessibilityLabel(pick.label).accessibilityValue(count > 0 ? "\(count) 条未读" : "")
    }

    private func finish(_ pick: Pick?) {
        guard !closing else { return }
        closing = true
        withAnimation(reduce ? nil : UniMotion.fold) {
            revealed = false
        } completion: { close(pick) }
    }
}
