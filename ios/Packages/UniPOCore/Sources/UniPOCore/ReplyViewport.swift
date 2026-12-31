import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A tap owns one positioning request. A late load for the same root must not
/// inherit a second tap, or move the reader after a drag or a change of identity.
public struct ReplyViewport: Equatable {
    public struct Request: Equatable {
        public let root: Int64
        public let opening: Bool
        fileprivate let generation: UInt64
    }

    public private(set) var pending: Request?
    public private(set) var generation: UInt64 = 0

    public init() {}

    public mutating func request(root: Int64, opening: Bool) {
        cancel()
        pending = Request(root: root, opening: opening, generation: generation)
    }

    public mutating func cancel() {
        generation &+= 1
        pending = nil
    }

    /// Only the first matching layout may move the viewport. Pagination,
    /// image loads and Dynamic Type changes can produce subsequent layouts.
    public mutating func consume(_ request: Request) -> Bool {
        guard pending == request else { return false }
        pending = nil
        return true
    }

    /// Keep part of the parent on screen even with the keyboard up or large text.
    public static func openingHeight(row: CGFloat, viewport: CGFloat, text: CGFloat) -> CGFloat {
        guard row.isFinite, viewport.isFinite, text.isFinite, row > 0, viewport > 0, text > 0 else { return 0 }
        return min(row, viewport * 0.75, text + 18)
    }
}
