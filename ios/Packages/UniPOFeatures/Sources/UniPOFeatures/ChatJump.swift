import SwiftUI
import UniPOCore
import UniPOUI

/// Resolve the target in the live list first. Only scroll on the next view
/// update, when the newly fetched rows have actually entered ScrollViewReader.
struct ChatJump: ViewModifier {
    @Binding var target: ReplyAnchor?
    let reader: ScrollViewProxy
    let active: Bool
    let lookup: @MainActor (ReplyAnchor) async -> ChatLookupResult
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var resolved: ReplyAnchor?
    @State private var status: String?

    func body(content: Content) -> some View {
        content
            .task(id: target) {
                resolved = nil
                status = nil
                guard active, let request = target else { return }
                status = "定位原消息…"
                let result = await lookup(request)
                guard !Task.isCancelled, request == target else { return }
                switch result {
                case .found:
                    status = nil
                    resolved = request
                case .failed: status = "加载失败，请重试"
                case .unavailable: status = "原消息已不可见"
                case .interrupted: target = nil; return
                }
                do { try await Task.sleep(for: .seconds(result == .found ? 1.8 : 3)) } catch { return }
                if target == request { target = nil }
            }
            .onChange(of: resolved) { _, request in
                guard active, let request, target == request else { return }
                withAnimation(still ? nil : UniMotion.change) { reader.scrollTo(request.id, anchor: .center) }
                UIAccessibility.post(notification: .announcement, argument: "已定位原消息")
            }
            .onChange(of: active) { _, visible in if !visible { target = nil } }
            .overlay(alignment: .top) {
                if let status, target != nil {
                    Button { target = nil } label: {
                        HStack(spacing: 8) {
                            Text(status).font(.subheadline.weight(.medium))
                            UniBarGlyph(.close, size: 14)
                        }.padding(.horizontal, 12).frame(minHeight: 44)
                            .softActionSurface(radius: 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("取消定位")
                    .padding(.vertical, 8)
                }
            }
    }
}

extension View {
    func quotedHighlight(_ active: Bool) -> some View {
        background {
            if active {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(UniColor.link.opacity(0.10))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(UniColor.link.opacity(0.32)))
                    .padding(-4).allowsHitTesting(false)
            }
        }
    }
}
