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

struct ReactionMark: View {
    let symbol: String
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var on: Bool { symbol == "heart.fill" || symbol == "bookmark.fill" }

    var body: some View {
        Image(systemName:symbol)
            .font(.system(size:size,weight:.medium))
            .animation(reduced ? nil : UniMotion.feedback,value:on)
            .contentTransition(reduced ? .identity : .opacity)
            .sensoryFeedback(.selection,trigger:on)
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

    var body: some View {
        Button(action:action) {
            HStack(spacing:4) {
                ReactionMark(symbol:symbol,size:16)
                if let count, count > 0, !size.isAccessibilitySize {
                    Text(count < 10_000 ? String(count) : String(format:"%.1f万",Double(count)/10000))
                        .uniFont(12,weight:.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .contentTransition(reduced ? .identity : .numericText(value:Double(count)))
                        .animation(reduced ? nil : UniMotion.change,value:count)
                }
            }
            .frame(minWidth:44,maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
        }
        .foregroundStyle(tint).buttonStyle(TactileButton(scale:0.91))
        .accessibilityLabel(title).accessibilityValue(count.map { String($0) } ?? "")
    }
}
