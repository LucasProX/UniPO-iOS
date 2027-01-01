import SwiftUI
import UniPOCore
import UniPOUI

struct CommunityConfirmation {
    let revision: UInt64
    let mark: CommunityMark
    let value: PostSignalValue
}
extension Notification.Name {
    static let communityConfirmation = Notification.Name("unipo.community.confirmation")
}

@MainActor
func communityTap(_ mark: CommunityMark, value: PostSignalValue, auth: AuthStore,
                  issue: @escaping (String) -> Void,
                  write: @escaping @MainActor (Bool) async throws -> PostSignalValue) {
    guard auth.isAuthenticated else { auth.requireLogin(); return }
    let revision = auth.authenticationRevision
    let store = CommunityMarks.shared
    guard store.choose(mark, value:value, revision:revision) else { return }
    Task {
        do {
            try? await Task.sleep(for:.milliseconds(110))
            try await store.flush(mark, revision:revision,
                                  current:{ auth.authenticationRevision == revision && auth.isAuthenticated },
                                  write:write, settled:{ confirmed in
                let event = CommunityConfirmation(revision:revision, mark:mark, value:confirmed)
                NotificationCenter.default.post(name:.communityConfirmation,object:event)
            })
        } catch {
            if revision == auth.authenticationRevision, !Task.isCancelled { issue(error.localizedDescription) }
        }
    }
}

struct SaveListing: View {
    let item: MarketItem
    var onImage = false
    let issue: (String) -> Void
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let state = CommunityMarks.shared.visible(item.saveMark, value:item.saveValue, revision:auth.authenticationRevision)
        ReactionButton(selected: state.on) {
            let revision = auth.authenticationRevision
            communityTap(item.saveMark, value:item.saveValue, auth:auth, issue:issue) { on in
                let result = try await APIClient.shared.favoriteMarketItem(item.id, enabled:on, expectedRevision:revision)
                guard result.seller.id == item.seller.id else { throw URLError(.cannotParseResponse) }
                return result.saveValue
            }
        } label: { pulse in
            if onImage {
                ReactionMark(symbol: state.on ? "star.fill" : "star", size: 17, pulse: pulse)
                    .foregroundStyle(state.on ? UniColor.link : UniColor.ink)
                    .frame(width:35,height:35)
                    .background(UniColor.surface.opacity(solid ? 1 : 0.93), in:Circle())
                    .frame(width:46,height:46).contentShape(Rectangle())
            } else {
                VStack(spacing:3) {
                    ReactionMark(symbol: state.on ? "star.fill" : "star", size: 20, pulse: pulse)
                    Text(state.on ? "已收藏" : "收藏").font(.caption)
                        .contentTransition(reduced ? .identity : .opacity)
                        .animation(reduced ? nil : UniMotion.change, value: state.on)
                }.frame(minWidth:47,minHeight:44).foregroundStyle(state.on ? UniColor.link : UniColor.ink)
            }
        }
        .buttonStyle(TactileButton(scale: 0.94))
        .disabled(item.mine || (item.status != "LISTED" && !state.on))
        .accessibilityLabel(state.on ? "取消收藏" : "收藏")
        .accessibilityValue(item.title)
    }
}

extension View {
    @ViewBuilder func listingSource(id:Int64, space:Namespace.ID, reduce:Bool) -> some View {
        if #available(iOS 18.0, *), !reduce {
            matchedTransitionSource(id:id,in:space) { source in
                source.clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
            }
        } else { self }
    }
    @ViewBuilder func listingZoom(id:Int64, space:Namespace.ID, reduce:Bool) -> some View {
        if #available(iOS 18.0, *), !reduce {
            navigationTransition(.zoom(sourceID:id,in:space))
        } else { self }
    }
}
