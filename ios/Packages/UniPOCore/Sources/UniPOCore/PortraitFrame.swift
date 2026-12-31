import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Offset in points of a scaled-to-fill portrait inside a square crop.
/// At unit zoom a wide or tall photo can still pan along its longer axis.
public enum PortraitFrame {
    public static func clamp(_ offset: CGSize, image: CGSize, side: CGFloat, zoom: CGFloat) -> CGSize {
        guard side.isFinite, side > 0, image.width.isFinite, image.height.isFinite,
              min(image.width, image.height) > 0, zoom.isFinite else { return .zero }
        let scale = side / min(image.width, image.height) * max(1, min(4, zoom))
        func limit(_ position: CGFloat, extent: CGFloat) -> CGFloat {
            let bound = max(0, (extent * scale - side) / 2)
            return position.isFinite ? min(bound, max(-bound, position)) : 0
        }
        return CGSize(width: limit(offset.width, extent: image.width),
                      height: limit(offset.height, extent: image.height))
    }
}
