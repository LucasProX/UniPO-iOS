import SwiftUI

/// Chat jump controls and document previews sit on opaque paper. The tab bar
/// is the system component that owns Liquid Glass and its accessibility fallback.
public extension View {
    func softActionSurface(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(UniColor.surface, in: shape)
            .overlay(shape.strokeBorder(UniColor.mist, lineWidth: 0.75).allowsHitTesting(false))
            .shadow(color: UniColor.artInk.opacity(0.06), radius: 6, y: 2)
    }
}
