import Foundation

/// A suggestion belongs to this form only. It never derives from the phone,
/// account, avatar or verification code, and only first-time registration uses it.
public struct RegistrationNickname: Equatable {
    public let suggestion: String
    public var entry = ""

    public init(previous: String = "") {
        let names = ["青柠","晚风","云朵","松果","青禾","小满","星野","山茶","南风","星河","四月","青竹"]
        suggestion = (names.filter { !previous.hasPrefix($0) }.randomElement() ?? "青柠") +
            "同学\(Int.random(in: 100000...999999))"
    }

    public var resolved: String {
        let name = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? suggestion : name
    }

    public var isValid: Bool { resolved.utf16.count <= ProfileEdit.nicknameLimit }

    public func warning(phone: String) -> String? {
        guard isValid else { return "昵称最多 40 个字" }
        if CampusLogin.isMobile(phone), CampusLogin.mobileInput(resolved) == phone {
            return "昵称会公开，请换一个与手机号不同的名字。"
        }
        return nil
    }

    /// Older registration flows used the full account or the final four digits.
    /// Never re-submit one of these values during automatic profile setup.
    public func onboardingName(_ stored: String?) -> String {
        let value = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalized = CampusLogin.mobileInput(value)
        let legacy = normalized.hasPrefix("同学") && normalized.count == 6 &&
            normalized.suffix(4).allSatisfy(\.isNumber)
        guard !value.isEmpty, !normalized.contains("@"), !legacy,
              !CampusLogin.isMobile(normalized) else { return suggestion }
        return value
    }
}

/// Keep phone text in the form only. In particular never submit a prefix of a
/// longer number or a concatenation of two numbers pasted from contacts.
public enum CampusLogin {
    public static func mobileInput(_ raw: String) -> String {
        let stripped = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        let number = stripped.filter { !$0.isWhitespace && !"-()".contains($0) }
        for prefix in ["+86", "0086", "86"] where number.hasPrefix(prefix) && number.count == prefix.count + 11 {
            return String(number.dropFirst(prefix.count))
        }
        return number
    }

    public static func isMobile(_ text: String) -> Bool {
        text.utf8.count == 11 && text.hasPrefix("1") &&
            text.dropFirst().first.map { ("3"..."9").contains($0) } == true &&
            text.utf8.allSatisfy { (48...57).contains($0) }
    }

    public static func codeInput(_ raw: String) -> String {
        let digits = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        return String(digits.filter { $0.isASCII && $0.isNumber }.prefix(4))
    }
}

/// Use elapsed time, including sleep, rather than one decrement per timer
/// firing. The resend wait is independent of the lifetime of the OTP.
public struct SmsResendWindow: Equatable {
    private let started: ContinuousClock.Instant

    public init(now: ContinuousClock.Instant = .now) { started = now }

    public func remaining(at now: ContinuousClock.Instant = .now) -> Int {
        let elapsed = max(0, started.duration(to: now).components.seconds)
        return Int(max(0, 60 - elapsed))
    }
}
