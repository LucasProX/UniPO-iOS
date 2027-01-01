import Foundation

/// A counter mirrors the actual request contract. A composed character can
/// contain more than one UTF-16 unit, so never truncate the text being edited.
public struct WritingLimit: Equatable, Sendable {
    public let used: Int
    public let limit: Int

    public init(_ text: String, limit: Int) {
        self.used = text.utf16.count
        self.limit = max(1, limit)
    }

    public var remaining: Int { limit - used }
    public var ratio: Double { min(1, Double(used) / Double(limit)) }
    public var over: Bool { remaining < 0 }
    public var approaching: Bool { remaining <= min(80, max(6, limit / 8)) }
}

/// Repeated steps are measured from the start of one continuous press. The
/// underlying Button owns repetition, keyboard activation and cancellation.
public enum HeldStep {
    public static func multiplier(at elapsed: TimeInterval, step: Int, in limits: ClosedRange<Int>) -> Int {
        guard step > 0, elapsed.isFinite, elapsed >= 0.85 else { return 1 }
        let (distance, overflow) = limits.upperBound.subtractingReportingOverflow(limits.lowerBound)
        let steps = overflow ? Int.max : distance / step
        if elapsed >= 2.1 && steps >= 100 { return 25 }
        return steps >= 20 ? 5 : 1
    }

    public static func next(_ value: Int, direction: Int, step: Int, multiplier: Int,
                            in limits: ClosedRange<Int>) -> Int {
        let current = min(limits.upperBound, max(limits.lowerBound, value))
        guard direction != 0, step > 0 else { return current }
        let forward = direction > 0
        let edge = forward ? limits.upperBound : limits.lowerBound
        let (stride, overflow) = step.multipliedReportingOverflow(by: max(multiplier, 1))
        guard !overflow else { return edge }
        // As the gear changes, stop at the next round number, including below zero.
        let remainder = current % stride
        let delta: Int
        if multiplier <= 1 || remainder == 0 {
            delta = forward ? stride : -stride
        } else if forward {
            delta = remainder > 0 ? stride - remainder : -remainder
        } else {
            delta = remainder > 0 ? -remainder : -stride - remainder
        }
        let (result, tooLarge) = current.addingReportingOverflow(delta)
        guard !tooLarge else { return edge }
        return min(limits.upperBound, max(limits.lowerBound, result))
    }
}

/// Preview counts cover only the currently visible, already fetched selection.
/// Store no seller, media, title, location or listing identifiers.
public struct ListingSample: Equatable, Sendable {
    public let condition: String
    public let cents: Int

    public init(condition: String, cents: Int) {
        self.condition = condition
        self.cents = cents
    }

    public func fits(_ choice: String, cap: Int?) -> Bool {
        cents >= 0 && (choice.isEmpty || choice == condition) && (cap.map { cents <= $0 } ?? true)
    }
}
