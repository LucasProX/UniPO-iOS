import SwiftUI
import UniPOCore

/// The title gets the available width. Decorative marks disappear at larger text sizes.
struct CampusIllustratedHeading<Content: View>: View {
    let artwork: String?
    var width: CGFloat = 64
    var landscape = false
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if artwork != nil, type < .xxLarge {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:10) {
                    content()
                        .frame(minWidth:172,idealWidth:178,maxWidth:.infinity,alignment:.leading)
                    ServiceGlyph(landscape ? .route : .poll, size: min(width, 25))
                }
                content()
            }
        } else {
            content()
        }
    }
}

extension CampusItem {
    var ballotArtwork: String? {
        guard kind == .poll, live, imageUrl.flatMap(AppConfig.absoluteURL) == nil else { return nil }
        return closed && points > 0 ? "ballot_prize" : "ballot_pick"
    }
}
