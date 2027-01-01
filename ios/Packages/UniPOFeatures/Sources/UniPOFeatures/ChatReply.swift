import SwiftUI
import UniPOCore
import UniPOUI

/// The quote itself is a conversation-local key. Display text only from an already authorized page.
struct ReplyAnchor: Identifiable, Hashable {
    let id: Int64
    let conversation: Int64
    let request = UUID()
}

struct ChatReplyLine: View {
    let peer: String
    let original: MessageView?
    var composing = false
    var open: () -> Void
    @Environment(AuthStore.self) private var auth

    private var summary: String {
        guard let original else { return "轻点查看原消息" }
        if original.attachment == nil,
           let card = CampusCard(message:original.content,space:CardEnvironment.space) {
            return card.label + " · " + card.title
        }
        return original.replyPreview.replacingOccurrences(of:"\n",with:" ")
    }
    private var author: String {
        guard let original else { return composing ? "引用回复" : "查看原消息" }
        let name = original.senderId == auth.profile?.id ? "我" : peer
        let item = composing ? original.source.map { " · " + $0.title } ?? "" : ""
        return (composing ? "回复 " : "") + name + item
    }
    var body: some View {
        Button(action:open) {
            HStack(spacing:9) {
                if composing {
                    Capsule().fill(UniColor.link).frame(width:3,height:32)
                } else {
                    Image(systemName:"arrowshape.turn.up.left.fill")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if composing {
                    VStack(alignment:.leading,spacing:2) {
                        Text(verbatim:author).font(.footnote.weight(.semibold)).foregroundStyle(UniColor.link)
                        Text(verbatim:summary).font(.footnote).foregroundStyle(.secondary)
                    }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                } else {
                    Text(verbatim:original == nil ? author : author + " · " + summary)
                        .multilineTextAlignment(.leading).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal,composing ? 0 : 10).padding(.vertical,composing ? 4 : 7)
            .background(composing ? Color.clear : Color.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("查看这条消息的上下文")
    }
}

struct ChatReplyGesture: ViewModifier {
    var enabled: Bool
    let invoke: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @GestureState private var distance: CGFloat = 0
    private let threshold: CGFloat = 62
    private var armed: Bool { distance >= threshold }
    private var travel: CGFloat {
        let value = min(distance,threshold) + min(20,max(0,distance-threshold) * 0.19)
        return reduced ? value * 0.82 : value
    }
    private func pull(_ step: DragGesture.Value) -> CGFloat {
        let left = -step.translation.width
        guard step.startLocation.x > 14, left > 1.6 * abs(step.translation.height) else { return 0 }
        return left
    }

    @ViewBuilder func body(content: Content) -> some View {
        if !enabled { content }
        else {
            content
                .offset(x:-travel)
                .background(alignment:.trailing) {
                    Image(systemName:"arrowshape.turn.up.left.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(armed ? UniColor.actionInk : UniColor.secondary)
                        .frame(width:34,height:34)
                        .background(armed ? UniColor.actionFill : UniColor.paper,in:Circle())
                        .scaleEffect(reduced ? 1 : 0.6 + min(1,distance/threshold)*0.4)
                        .opacity(Double(min(1,distance/threshold)))
                        .padding(.trailing,7).accessibilityHidden(true).allowsHitTesting(false)
                }
                .animation(reduced || distance > 0 ? nil : UniMotion.transition,value:distance)
                .sensoryFeedback(.selection,trigger:armed) { old,new in !old && new }
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance:16,coordinateSpace:.global)
                    .updating($distance) { value, drag, _ in drag = pull(value) }
                    .onEnded { value in if pull(value) >= threshold { invoke() } })
                .accessibilityAction(named:"引用回复") { invoke() }
        }
    }
}
