import SwiftUI
import UniPOCore
import UniPOUI

extension Notification.Name {
    static let campusPostMetric = Notification.Name("unipo.post.metric")
}

struct MetricChange {
    let post: Int64
    let revision: UInt64
    let signal: PostSignal
    let value: PostSignalValue
    func apply(_ item: PostView) -> PostView {
        item.id == post ? item.applying(value,to:signal) : item
    }
}

extension View {
    @MainActor func applyingPostMetrics(_ auth: AuthStore, receive: @escaping (MetricChange) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for:.campusPostMetric)) { note in
            if let change = note.object as? MetricChange, auth.authenticationRevision == change.revision {
                receive(change)
            }
        }
    }
}

@MainActor
func campusReaction(_ signal: PostSignal, on post: PostView, using auth: AuthStore,
                    issue: @escaping (String) -> Void) {
    guard auth.isAuthenticated else { auth.requireLogin(); return }
    guard post.status != "pending" else { return }
    let revision = auth.authenticationRevision
    let writer = ImmediateReactions.shared
    guard writer.choose(signal,for:post,revision:revision) else { return }
    let id = post.id
    Task {
        do {
            try? await Task.sleep(for:.milliseconds(110))
            try await writer.flush(signal,id:id,revision:revision,
                                   current:{ revision == auth.authenticationRevision && auth.isAuthenticated },
                                   write:{ on in
                switch signal {
                case .heart: _ = try await APIClient.shared.likePost(id:id,liked:!on)
                case .save: _ = try await APIClient.shared.favoritePost(id:id,favorited:!on)
                }
            },committed:{ value in
                let payload = MetricChange(post:id,revision:revision,signal:signal,value:value)
                NotificationCenter.default.post(name:.campusPostMetric,object:payload)
            })
        } catch {
            if revision == auth.authenticationRevision, !Task.isCancelled { issue(error.localizedDescription) }
        }
    }
}

/// The state still comes from the existing optimistic writer or comment reply.
/// Only a matching local tap may produce a pulse. Hydration, cross-page updates,
/// permission changes and failed-write rollbacks update the symbol quietly.
struct ReactionButton<Label: View>: View {
    let selected: Bool?
    let action: () -> Void
    @ViewBuilder let label: (Int) -> Label
    @Environment(\.uniMenuViewer) private var viewer
    @Environment(\.scenePhase) private var phase
    @State private var request: (target: Bool, owner: String, date: ContinuousClock.Instant)?
    @State private var pulse = 0

    var body: some View {
        Button {
            if let selected { request = (!selected, viewer, ContinuousClock().now) }
            action()
        } label: {
            label(pulse)
        }
        .onChange(of: selected) { _, value in
            defer { self.request = nil }
            guard let request, request.owner == viewer, phase == .active, request.target == value,
                  request.date.duration(to: ContinuousClock().now) < .seconds(6) else { return }
            pulse &+= 1
        }
        .onChange(of: phase) { _, _ in request = nil }
        .onChange(of: viewer) { _, _ in request = nil }
        .onDisappear { request = nil }
        .sensoryFeedback(.selection, trigger: pulse)
    }
}

struct ReactionMark: View {
    let symbol: String
    let size: CGFloat
    let pulse: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase

    static func selection(_ symbol: String) -> Bool? {
        switch symbol {
        case "heart", "bookmark", "star": return false
        case "heart.fill", "bookmark.fill", "star.fill": return true
        default: return nil
        }
    }

    var body: some View {
        let selection = Self.selection(symbol)
        let icon = Image(systemName: symbol)
            .font(.system(size: size, weight: .medium))
            .contentTransition(reduced ? .identity : .opacity)
            .animation(reduced ? nil : UniMotion.feedback, value: selection)
        if let active = selection, !reduced, phase == .active {
            icon.keyframeAnimator(initialValue: Double(1), trigger: pulse) { view, progress in
                view.modifier(ReactionPhase(progress: progress, size: size, active: active,
                                            bookmark: symbol.hasPrefix("bookmark"), star: symbol.hasPrefix("star")))
            } keyframes: { _ in
                KeyframeTrack {
                    MoveKeyframe(0.0)
                    LinearKeyframe(1.0, duration: active ? 0.49 : 0.23)
                }
            }
        } else { icon }
    }
}

private struct ReactionPhase: ViewModifier {
    let progress: Double
    let size: CGFloat
    let active, bookmark, star: Bool

    func body(content: Content) -> some View {
        let remaining = 1 - progress
        let snap = sin(progress * .pi * 2) * remaining
        let turn = star && active ? -144 * remaining * remaining * remaining : 0
        let lift = bookmark ? (active ? -2.8 : 1.3) * sin(progress * .pi) : 0
        let fill = bookmark && active ? min(1, 4 * progress) : 1
        let side = min(44, size * 2.65)
        content
            .scaleEffect(CGFloat(fill))
            .background {
                if fill < 1 {
                    Image(systemName: "bookmark")
                        .font(.system(size: size, weight: .medium))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .scaleEffect(CGFloat(1 + (active ? 0.25 : -0.13) * snap))
            .rotationEffect(.degrees(turn))
            .offset(y: CGFloat(lift))
            .overlay {
                if active, !bookmark, progress > 0, progress < 1 {
                    ReactionHalo(progress: progress, star: star)
                        .frame(width: side, height: side)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

private struct ReactionHalo: View {
    let progress: Double
    let star: Bool

    var body: some View {
        Canvas { context, bounds in
            let center = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
            let reach = min(bounds.width, bounds.height) / 2 - 1
            let p = CGFloat(progress)
            let radius = reach * (0.32 + 0.68 * (1 - (1 - p) * (1 - p)))
            let ink = star ? UniColor.saved : UniColor.heart
            if !star {
                // Leave the neighboring count unobscured, including during 9 → 10.
                let ring = radius * 0.56
                let circle = CGRect(x: center.x - ring, y: center.y - ring,
                                    width: 2 * ring, height: 2 * ring)
                context.stroke(Path(ellipseIn: circle), with: .color(ink.opacity(0.36 * (1 - progress))),
                               lineWidth: 1.1)
            }
            let rays = star ? 5 : 8
            for index in 0..<rays {
                if !star && (index == 2 || index == 6) { continue }
                let angle = CGFloat(index) * 2 * .pi / CGFloat(rays) - .pi / 2
                let begin = radius - sin(.pi * p) * (star ? 4.4 : 1.6)
                var path = Path()
                path.move(to: CGPoint(x: center.x + cos(angle) * begin, y: center.y + sin(angle) * begin))
                path.addLine(to: CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius))
                context.stroke(path, with: .color(ink.opacity(0.72 * sin(.pi * progress))),
                               style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
            }
        }
    }
}

struct MetricDigits: View {
    let count: Int
    var fallback = ""
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var text: String {
        if count <= 0 { return fallback }
        return count < 10_000 ? String(count) : String(format: "%.1f万", Double(count) / 10_000)
    }

    var body: some View {
        Text(text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .contentTransition(reduced ? .identity : .numericText(value: Double(count)))
            .animation(reduced ? nil : UniMotion.change, value: count)
            .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 4)))
    }
}

/// Four equal touch targets on both kinds of recommendation rows.
struct StreamMetric: View {
    let symbol: String
    let title: String
    var count: Int? = nil
    var tint: Color = UniColor.tertiary
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size

    private var markInk: Color {
        switch symbol {
        case "heart.fill": return UniColor.heart
        case "bookmark.fill", "star.fill": return UniColor.saved
        case "heart": return UniColor.heartCount
        case "bookmark", "star": return UniColor.savedCount
        case "arrowshape.turn.up.right": return UniColor.shared
        default: return tint
        }
    }

    private var countInk: Color {
        switch symbol {
        case "heart", "heart.fill": return UniColor.heartCount
        case "bookmark", "bookmark.fill", "star", "star.fill": return UniColor.savedCount
        case "arrowshape.turn.up.right": return UniColor.shareCount
        default: return tint
        }
    }

    var body: some View {
        ReactionButton(selected: ReactionMark.selection(symbol), action: action) { pulse in
            HStack(spacing:4) {
                ReactionMark(symbol: symbol, size: 16, pulse: pulse).foregroundStyle(markInk)
                if let count, count > 0, !size.isAccessibilitySize {
                    MetricDigits(count: count).uniFont(12, weight: .medium).foregroundStyle(countInk)
                }
            }
            .animation(reduced ? nil : UniMotion.change, value: (count ?? 0) > 0)
            .frame(minWidth:44,maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
        }
        .foregroundStyle(tint).buttonStyle(TactileButton(scale:0.91))
        .accessibilityLabel(title).accessibilityValue(count.map { String($0) } ?? "")
    }
}

/// Source and destination share the stable post ID within the current feed only.
/// The source remains in the lazy stack so a cancelled swipe doesn't change the cursor.
extension View {
    @ViewBuilder func fromPost(_ id: Int64, in scope: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let scope {
            matchedTransitionSource(id: id, in: scope) { source in
                source.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        } else { self }
    }

    @ViewBuilder func expandPost(_ id: Int64, in scope: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let scope {
            navigationTransition(.zoom(sourceID: id, in: scope))
        } else { self }
    }
}

/// Only a pull *starting* at the title can leave a post. A scroll back from a long
/// thread, a pinch on a picture and a gesture that dismisses a keyboard stay here.
struct PostPullReturn: ViewModifier {
    var enabled: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var atTop = true
    @State private var armed: Bool?
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y <= -geometry.contentInsets.top + 1
                } action: { _, value in atTop = value }
                .simultaneousGesture(drag)
                .onChange(of: dragging) { _, active in
                    if !active { armed = nil }
                }
        } else {
            content
                .onPreferenceChange(PostTopEdge.self) { y in atTop = y >= -1 }
                .simultaneousGesture(drag)
                .onChange(of: dragging) { _, active in
                    if !active { armed = nil }
                }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { movement in
                if armed == nil { armed = atTop && enabled && movement.translation.height > 0 }
            }
            .onEnded { movement in
                defer { armed = nil }
                guard armed == true, enabled, atTop,
                      movement.translation.height > 68,
                      movement.translation.height > abs(movement.translation.width) * 1.6 else { return }
                dismiss()
            }
    }
}

struct PostTopEdge: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
