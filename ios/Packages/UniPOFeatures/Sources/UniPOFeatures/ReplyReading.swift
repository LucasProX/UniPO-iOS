import SwiftUI
import UniPOUI
import UniPOCore

/// Keep the target distinct from the Int64 identifiers used by notifications
/// and sent-comment receipts. A long reply can exceed the entire viewport.
enum ReplyLanding: Hashable {
    case opening(Int64)
    case button(Int64)
}

private struct ReplyReady: PreferenceKey {
    static var defaultValue: ReplyViewport.Request? { nil }
    static func reduce(value: inout ReplyViewport.Request?, nextValue: () -> ReplyViewport.Request?) {
        if let next = nextValue() { value = next }
    }
}

private struct ReplyOpening: View {
    let root: Int64
    let request: ReplyViewport.Request?
    @ScaledMetric(relativeTo: .body) private var textHeight: CGFloat = 112

    var body: some View {
        GeometryReader { row in
            Color.clear
                .containerRelativeFrame(.vertical, alignment: .top) { length, _ in
                    ReplyViewport.openingHeight(row: row.size.height, viewport: length, text: textHeight)
                }
                .id(ReplyLanding.opening(root))
                .preference(key: ReplyReady.self,
                            value: row.size.height > 0 && request?.root == root && request?.opening == true ? request : nil)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ReplyReading: ViewModifier {
    let reader: ScrollViewProxy
    @Binding var viewport: ReplyViewport
    let interrupted: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        observingScroll(content)
            .onPreferenceChange(ReplyReady.self) { ready in
                guard let ready, viewport.consume(ready) else { return }
                // The nil anchor scrolls just enough to reveal the bounded opening.
                // Already visible replies leave the user's reading position untouched.
                withAnimation(reduced ? nil : UniMotion.change) {
                    reader.scrollTo(ReplyLanding.opening(ready.root))
                }
            }
            .task(id: viewport.pending) {
                guard let request = viewport.pending, !request.opening else { return }
                // The old button may have been many screens below the root. Wait
                // for its collapsed layout, including when the root is a lazy row.
                await Task.yield()
                guard !Task.isCancelled, viewport.consume(request) else { return }
                withAnimation(reduced ? nil : UniMotion.change) {
                    reader.scrollTo(ReplyLanding.button(request.root), anchor: .center)
                }
            }
            .onDisappear(perform: stop)
    }

    @ViewBuilder private func observingScroll(_ content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating { stop() }
            }
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 8).updating($dragging) { _, state, _ in state = true }
            ).onChange(of: dragging) { _, active in if active { stop() } }
        }
    }

    private func stop() {
        viewport.cancel()
        interrupted()
    }
}

extension View {
    func replyReading(_ reader: ScrollViewProxy, viewport: Binding<ReplyViewport>,
                      interrupted: @escaping () -> Void) -> some View {
        modifier(ReplyReading(reader: reader, viewport: viewport, interrupted: interrupted))
    }

    func replyOpening(first: Bool, root: Int64, request: ReplyViewport.Request?) -> some View {
        background {
            if first { ReplyOpening(root: root, request: request) }
        }
    }
}
