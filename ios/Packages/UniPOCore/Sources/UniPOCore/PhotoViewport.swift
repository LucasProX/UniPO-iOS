import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Translation is in viewport points, after fitting and scaling the image.
/// Short edges stay centered even when the long edge can pan.
public struct PhotoViewport: Equatable {
    public private(set) var zoom: CGFloat = 1
    public private(set) var offset: CGSize = .zero

    public init() {}

    public func moved(by delta: CGSize, image: CGSize, in viewport: CGSize) -> Self {
        guard delta.width.isFinite, delta.height.isFinite else { return self }
        var next = self
        next.offset.width += delta.width
        next.offset.height += delta.height
        return next.fitted(image:image,in:viewport)
    }

    public func scaled(by factor: CGFloat, at point: CGPoint, image: CGSize, in viewport: CGSize) -> Self {
        guard factor.isFinite, factor > 0, point.x.isFinite, point.y.isFinite,
              let fit = Self.fit(image,in:viewport) else { return self }
        var next = self
        next.zoom = min(fit.ceiling,max(1,zoom * factor))
        let change = next.zoom / zoom
        next.offset.width = offset.width * change + (viewport.width / 2 - point.x) * (change - 1)
        next.offset.height = offset.height * change + (viewport.height / 2 - point.y) * (change - 1)
        return next.fitted(image:image,in:viewport)
    }

    public func toggled(at point: CGPoint, image: CGSize, in viewport: CGSize) -> Self {
        guard zoom <= 1, let fit = Self.fit(image,in:viewport) else { return Self() }
        let fill = max(viewport.width / fit.width,viewport.height / fit.height)
        return scaled(by:max(2.5,fill),at:point,image:image,in:viewport)
    }

    public func fitted(image: CGSize, in viewport: CGSize) -> Self {
        guard zoom > 1, let fit = Self.fit(image,in:viewport) else { return Self() }
        var next = self
        next.zoom = min(zoom,fit.ceiling)
        let x = max(0,(fit.width * next.zoom - viewport.width) / 2)
        let y = max(0,(fit.height * next.zoom - viewport.height) / 2)
        next.offset.width = min(x,max(-x,offset.width))
        next.offset.height = min(y,max(-y,offset.height))
        return next
    }

    private static func fit(_ image: CGSize, in viewport: CGSize) -> (width: CGFloat,height: CGFloat,ceiling: CGFloat)? {
        guard [image.width,image.height,viewport.width,viewport.height].allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        let ratio: CGFloat = min(viewport.width / image.width,viewport.height / image.height)
        let w = image.width * ratio, h = image.height * ratio
        guard w.isFinite, h.isFinite, w > 0, h > 0 else { return nil }
        // Tall screenshots and scanned notices need enough zoom to fill the short edge.
        return (w,h,min(12,max(4,viewport.width / w,viewport.height / h)))
    }
}
