import SwiftUI
import UniPOUI

/// Direct and group IDs come from different tables. Keep their source rows
/// distinct even when the server assigns the same numeric ID to both.
enum ConversationOrigin: Hashable {
    case direct(Int64)
    case group(Int64)
}

extension View {
    @ViewBuilder func conversationSource(_ id: ConversationOrigin, in space: Namespace.ID, still: Bool) -> some View {
        if #available(iOS 18.0, *), !still {
            matchedTransitionSource(id: id, in: space) { source in
                source.clipShape(RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
            }
        } else { self }
    }

    /// Search, notification, drafts and background restoration have no visible
    /// source. Let NavigationStack handle them, including interactive back.
    @ViewBuilder func conversationEntrance(_ id: ConversationOrigin, from source: ConversationOrigin?,
                                            in space: Namespace.ID, still: Bool) -> some View {
        if #available(iOS 18.0, *), !still, source == id {
            navigationTransition(.zoom(sourceID: id, in: space))
        } else { self }
    }
}
