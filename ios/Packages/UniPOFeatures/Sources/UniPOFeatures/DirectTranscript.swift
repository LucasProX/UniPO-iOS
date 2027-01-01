import SwiftUI
import UniPOCore
import UniPOUI

/// Only the live timeline measures rows. History windows, search hits and quotes are passive.
private struct DirectMeasurement: Equatable {
    var frames: [Int64: CGRect] = [:]
    var height: CGFloat = 0
}

private struct DirectRowFrames: PreferenceKey {
    static var defaultValue: DirectMeasurement { DirectMeasurement() }
    static func reduce(value: inout DirectMeasurement, nextValue: () -> DirectMeasurement) {
        value.frames.merge(nextValue().frames, uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func directFrame(_ id: Int64, in thread: Int64) -> some View {
        background(GeometryReader { bounds in
            Color.clear.preference(key: DirectRowFrames.self,
                value: DirectMeasurement(frames:[id: bounds.frame(in: .named("direct-\(thread)"))]))
        })
    }
}

private struct ScrollActivity: ViewModifier {
    @Binding var moving: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in moving = phase != .idle }
        } else {
            content
        }
    }
}

struct DirectTranscript<Content: View>: View {
    let store: MessagesStore
    let conversation: Int64
    let owner: Int64?
    let active: Bool
    @Binding var target: ReplyAnchor?
    @ViewBuilder let rows: (ScrollViewProxy) -> Content
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var viewport = DirectViewport()
    @State private var scrolling = false

    private var unseen: [Int64] {
        guard let owner else { return [] }
        return store.messages.compactMap {
            $0.conversationId == conversation && $0.receiverId == owner && $0.read != true ? $0.id : nil
        }
    }

    var body: some View {
        let unread = unseen
        let candidates: Set<Int64> = active && !scrolling && target == nil ? viewport.readable.intersection(unread) : []
        GeometryReader { bounds in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        rows(proxy)
                        Color.clear.frame(height: 1).directFrame(0, in: conversation).id("message-bottom")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                }
                .coordinateSpace(name: "direct-\(conversation)")
                .defaultScrollAnchor(.bottom)
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .modifier(ScrollActivity(moving: $scrolling))
                .refreshable {
                    await store.synchronizeMessages()
                    await store.refreshAttachments()
                    await store.refreshReceipts()
                }
                // Keyboard and multi-line input can change the height without moving any row.
                .transformPreference(DirectRowFrames.self) { $0.height = bounds.size.height }
                .onPreferenceChange(DirectRowFrames.self) { measurement in
                    let next = DirectViewport(measurement.frames, height: measurement.height)
                    if viewport != next { viewport = next }
                }
                .onChange(of: store.messages.last?.id) { old, _ in
                    if target == nil && (old == nil || viewport.following && !scrolling) { end(proxy, animated: old != nil) }
                }
                .onChange(of: store.scrollToBottomRevision) { _, _ in
                    target = nil
                    end(proxy, animated: false)
                }
                .modifier(ChatJump(target: $target, reader: proxy, active: active) { request in
                    guard request.conversation == conversation else { return .interrupted }
                    return await store.locate(message: request.id, in: conversation)
                })
                .overlay(alignment: .topTrailing) {
                    if let earlier = unread.first, let first = viewport.first, earlier < first {
                        jump("上方未读", "arrow.up") {
                            withAnimation(still ? nil : UniMotion.change) {
                                proxy.scrollTo(earlier, anchor: .center)
                            }
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !viewport.following, let last = viewport.last {
                        let count = unread.filter { $0 > last }.count
                        jump(count > 0 ? "\(count) 条新消息" : "最新", "arrow.down", unread: count,
                             latest: unread.last) {
                            target = nil
                            end(proxy, animated: true)
                        }.accessibilityLabel("回到最新消息")
                            .accessibilityValue(count > 0 ? "\(count) 条新消息" : "")
                    }
                }
            }
        }
        .task(id: candidates) {
            guard !candidates.isEmpty else { return }
            for wait in [420, 1600, 5200, 15000] {
                do { try await Task.sleep(for: .milliseconds(wait)) } catch { return }
                guard !Task.isCancelled else { return }
                if await store.confirmVisible(conversationID: conversation, ids: candidates) {
                    NotificationCenter.default.post(name: .unipoNotificationsRead, object: nil)
                    return
                }
            }
        }
    }

    private func end(_ proxy: ScrollViewProxy, animated: Bool) {
        withAnimation(still || !animated ? nil : UniMotion.change) {
            proxy.scrollTo("message-bottom", anchor: .bottom)
        }
    }

    private func jump(_ title: String, _ icon: String, unread: Int? = nil, latest: Int64? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let unread { LatestMessageLabel(count: unread, title: title, latest: latest, live: active) }
                else { Label(title, systemImage: icon) }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(UniColor.link)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .softActionSurface(radius:17)
        }
        .buttonStyle(TactileButton(scale: 0.96)).padding(10)
    }
}
