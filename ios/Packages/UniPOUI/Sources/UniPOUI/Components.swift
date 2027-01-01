import SwiftUI
import UniPOCore

public enum UniAvatarShape: Sendable {
    case rounded
    case circle
}

public struct UniAvatar: View {
    private let url: String?
    private let name: String
    private let size: CGFloat
    private let shape: UniAvatarShape

    public init(url: String?, name: String, size: CGFloat = 44, shape: UniAvatarShape = .rounded) {
        self.url = url
        self.name = name
        self.size = size
        self.shape = shape
    }

    public var body: some View {
        Group {
            if let parsed = AppConfig.absoluteURL(url), MediaURL.isPublicPhoto(parsed) {
                RemoteImage(url: parsed) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(UniAvatarClipShape(shape: shape, size: size))
    }

    // White initials stay readable at both ends of the gradient in either appearance.
    private static let monograms: [(UInt32, UInt32)] = [
        (0x58585C, 0x313133), (0xB54B87, 0x9F3268),
        (0x137E85, 0x096267), (0x007B97, 0x006279),
        (0xB65435, 0xA93928), (0x986023, 0x785025)
    ]

    private var fallback: some View {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Swift hashValue changes across launches. Keep a contact's color stable.
        let key = label.utf8.reduce(UInt32(0)) { ($0 &* 33) &+ UInt32($1) }
        let pair = Self.monograms[Int(key) % Self.monograms.count]
        return ZStack {
            LinearGradient(colors: [Color(hex: pair.0), Color(hex: pair.1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let initial = label.first {
                Text(String(initial).uppercased()).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Image(systemName: "person.fill")
            }
        }
        .font(.system(size: size * 0.4, weight: .semibold))
        .foregroundStyle(.white)
    }
}

private struct UniAvatarClipShape: Shape {
    let shape: UniAvatarShape
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        switch shape {
        case .circle:
            return Circle().path(in: rect)
        case .rounded:
            return RoundedRectangle(cornerRadius: size * 0.34, style: .continuous).path(in: rect)
        }
    }
}

public struct UniChip: View {
    private let text: String
    private let tint: Color

    public init(_ text: String, tint: Color = UniColor.secondary) {
        self.text = text
        self.tint = tint
    }

    public var body: some View {
        Text(text)
            .uniFont(11, weight: .semibold)
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(tint.opacity(0.09), in: Capsule())
    }
}

public struct UniPrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uniFont(16, weight: .semibold)
            .foregroundStyle(UniColor.actionInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(UniColor.selectedFill, in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.985 : 1)
            .animation(reduced ? nil : UniMotion.feedback, value: configuration.isPressed)
    }
}

public struct UniGhostButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uniFont(15, weight: .semibold)
            .foregroundStyle(UniColor.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(UniColor.mist.opacity(0.7), in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

public struct UniLoadingState: View {
    private let text: String

    public init(_ text: String = "加载中…") {
        self.text = text
    }

    public var body: some View {
        UniBusy(text)
            .foregroundStyle(UniColor.secondary)
            .tint(UniColor.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
    }
}

/// 统一空态：图标 + 标题 + 说明 + 可选操作。用在列表为空、尚无记录的地方。
public struct UniEmptyState: View {
    private let icon: String
    private let title: String
    private let message: String?
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(icon: String, title: String, message: String? = nil,
                actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.icon = icon
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        UniFeedback {
            Label(title, systemImage: icon)
        } description: {
            if let message, !message.isEmpty { Text(message) }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action).frame(minHeight: 44)
            }
        }
    }
}

/// 统一错误态：说明发生了什么 + 重试。接口失败必须显式展示，不能假装有数据。
public struct UniErrorState: View {
    private let message: String
    private let retryTitle: String
    private let retry: () -> Void

    public init(_ message: String?, retryTitle: String = "重试", retry: @escaping () -> Void) {
        self.message = (message?.isEmpty == false ? message : nil) ?? "请检查网络连接后重试。"
        self.retryTitle = retryTitle
        self.retry = retry
    }

    public var body: some View {
        UniFeedback {
            Label("暂时无法加载", systemImage: "exclamationmark.circle")
        } description: {
            Text(message)
        } actions: {
            Button(retryTitle, action: retry).frame(minHeight: 44)
        }
    }
}
