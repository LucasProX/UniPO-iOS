import SwiftUI
import UniPOCore
import UniPOUI

private struct StreamAtStart: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The first cell can be preloaded well before it returns to the viewport.
/// Only an actual top position turns a second tab tap into a refresh.
struct StreamStart: View {
    @Binding var atTop: Bool
    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(key:StreamAtStart.self,value:geo.frame(in:.scrollView).minY >= -1)
        }.frame(height:3)
            .onPreferenceChange(StreamAtStart.self) { atTop = $0 }
            .onDisappear { atTop = false }
    }
}

extension View {
    func campusSurface() -> some View {
        background(UniColor.surface)
            .padding(.vertical, 2.5)
            .background(UniColor.paper)
    }

    func trackStream(in height: CGFloat, active: Bool, revision: UInt64) -> some View {
        modifier(StreamExposure(height: height, enabled: active, revision: revision))
    }
}

struct StreamFooter: View {
    let feed: FeedStore
    let active: Bool
    var body: some View {
        if let message = feed.errorMessage, !feed.items.isEmpty {
            VStack(spacing: 8) {
                Text(message).font(.footnote).foregroundStyle(.secondary)
                Button("重新加载") { Task { await feed.retry() } }
                    .frame(minHeight:44).disabled(!active)
            }.padding(.vertical, 16)
        } else if feed.hasMore && active && feed.errorMessage == nil {
            UniBusy().padding(.vertical, 16)
                .accessibilityLabel("正在加载更多校园动态")
                .task(id: feed.pageSequence) { await feed.loadMore() }
        }
    }
}

/// Do not announce an empty feed or show a second spinner underneath the
/// session recovery banner. The timetable remains reachable in every state.
struct StreamOpening: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var waiting = false

    var body: some View {
        VStack(spacing:16) {
            if auth.isSessionRecoveryPending, auth.recoveryError != nil {
                SchoolIllustration().frame(width:148,height:80)
                Text("校园动态需要先确认登录状态")
                    .font(.headline).multilineTextAlignment(.center)
                Button("重新登录") { auth.requireLogin() }
                    .buttonStyle(UniAction()).frame(minHeight:44)
            } else if waiting && !auth.isRestoring {
                UniBusy("正在加载校园动态…")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .transition(still ? .identity : .opacity)
            }
        }
        .frame(maxWidth:.infinity,minHeight:146)
        .padding(.horizontal,24)
        .task {
            do { try await Task.sleep(for:.milliseconds(180)) } catch { return }
            withAnimation(still ? nil : UniMotion.feedback) { waiting = true }
        }
    }
}

struct StreamInvitation: View {
    @Environment(\.dynamicTypeSize) private var size
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing:13) {
            if !size.isAccessibilitySize {
                SchoolIllustration().frame(width:172,height:94).padding(.bottom,5)
            }
            Text(title).font(.headline).foregroundStyle(UniColor.ink).accessibilityAddTraits(.isHeader)
            Text(message).font(.subheadline).foregroundStyle(UniColor.secondary)
            Button(action:action) {
                Text(actionTitle).font(.subheadline.weight(.semibold))
                    .foregroundStyle(UniColor.actionInk).padding(.horizontal,21).padding(.vertical,8)
                    .frame(minHeight:46).background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:15,style:.continuous))
            }
            .buttonStyle(TactileButton(scale:0.97)).padding(.top,5)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal:false,vertical:true)
        .frame(maxWidth:380).frame(maxWidth:.infinity)
        .padding(.horizontal,26).padding(.vertical,40)
    }
}

struct StreamPositions: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newer in newer })
    }
}

/// A prefetched row is never a view. Track substantial visible area for a continuous interval.
private struct StreamExposure: ViewModifier {
    let height: CGFloat
    let enabled: Bool
    let revision: UInt64
    @State private var visible = [String]()
    @State private var reported = [String: Date]()
    @State private var presented = false

    func body(content: Content) -> some View {
        content
            .onAppear { presented = true }
            .onDisappear { presented = false }
            .onChange(of: revision) { _, _ in reported.removeAll(); visible.removeAll() }
            .onPreferenceChange(StreamPositions.self) { frames in
                visible = frames.compactMap { key, frame in
                    let amount = min(height, frame.maxY) - max(0, frame.minY)
                    return amount > 0 && amount * 2 >= min(height, frame.height) ? key : nil
                }.sorted()
            }
            .task(id: "\(revision)-\(presented && enabled)-\(visible.joined(separator: ","))") {
                guard enabled, presented, !visible.isEmpty else { return }
                do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
                guard !Task.isCancelled else { return }
                let now = Date()
                reported = reported.filter { now.timeIntervalSince($0.value) < 600 }
                let batch = visible.filter { reported[$0] == nil }
                guard !batch.isEmpty else { return }
                for key in batch { reported[key] = now }
                await APIClient.shared.acknowledgeStream(batch, revision: revision)
            }
    }
}

struct AuthorSignature: View {
    @Environment(\.colorScheme) private var scheme
    let labels: [String]
    var compact = true
    var body: some View {
        if !labels.isEmpty {
            Text(labels.map { "#" + $0 }.joined(separator: "   "))
                .uniFont(13, weight: .medium)
                .foregroundStyle(scheme == .dark ? Color(hex:0xFAFAFB) : Color(hex:0x242426))
                .lineLimit(compact ? 2 : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BranchButton: View {
    let count: Int
    let expanded: Bool
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            HStack(spacing: 7) {
                Rectangle().fill(Color(uiColor: .separator)).frame(width: 21, height: 1).accessibilityHidden(true)
                Text(expanded ? "收起回复" : "展开 \(count) 条回复")
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.medium))
                    .accessibilityHidden(true)
            }.font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(TactileButton())
            .accessibilityHint(expanded ? "回到这条评论" : "查看回复开头")
    }
}
