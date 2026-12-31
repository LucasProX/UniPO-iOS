import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Observation

/// A profile, a photo picker and a file preview may overlap in the same conversation.
@Observable @MainActor
public final class ChatCovers {
    private var tokens = Set<UUID>()
    public init() {}
    public var obscured: Bool { !tokens.isEmpty }
    public func set(_ id: UUID, shown: Bool) {
        guard tokens.contains(id) != shown else { return }
        if shown { tokens.insert(id) } else { tokens.remove(id) }
    }
}

/// Visible bounds are measured after the composer and keyboard have taken their space.
public struct DirectViewport: Equatable {
    public private(set) var readable = Set<Int64>()
    public private(set) var first: Int64?
    public private(set) var last: Int64?
    public private(set) var following = true

    public init() {}
    public init(_ frames: [Int64: CGRect], height: CGFloat) {
        guard height.isFinite, height > 0, !frames.isEmpty else { return }
        following = (frames[0]?.maxY ?? .infinity) <= height + 6
        for (id, box) in frames where id > 0 && box.height > 0 && box.height.isFinite && box.minY.isFinite {
            let visible = min(box.maxY, height) - max(box.minY, 0)
            guard visible > 0 else { continue }
            first = min(first ?? id, id)
            last = max(last ?? id, id)
            if visible >= 0.6 * min(box.height, height) { readable.insert(id) }
        }
    }
}

public struct RoomViewport: Equatable {
    public let end: CGFloat
    public let height: CGFloat
    public init(end: CGFloat, height: CGFloat) {
        self.end = end
        self.height = height
    }
    private var measurable: Bool { end.isFinite && height.isFinite && end > 0 && height > 0 }
    public var atEnd: Bool { measurable && end <= height + 5 }
    public var following: Bool { measurable && end <= height + 50 }
}
