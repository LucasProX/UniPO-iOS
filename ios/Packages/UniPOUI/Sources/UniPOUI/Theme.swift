import SwiftUI
import UIKit

public enum UniColor {
    private static func semantic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { trait in
            let color = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(color >> 16 & 255) / 255,
                           green: CGFloat(color >> 8 & 255) / 255, blue: CGFloat(color & 255) / 255, alpha: 1)
        })
    }
    // Text follows the reader’s appearance. Printed art and backgrounds under white type
    // have their own colors so that a system switch never inverts a photograph or a QR code.
    public static let ink = semantic(0x161A20, 0xF1F3F6)
    public static let inkSoft = semantic(0x263240, 0xDDE2EA)
    public static let surface = semantic(0xFFFFFF, 0x1A1C20)
    public static let paper = semantic(0xF4F5F7, 0x0F1013)
    public static let mist = semantic(0xE8EBEF, 0x30343B)
    public static let secondary = semantic(0x4A5461, 0xBCC4CF)
    public static let tertiary = semantic(0x626C79, 0xA4AEBD)
    public static let selectedFill = semantic(0x202936, 0x364764)
    public static let actionFill = semantic(0x305FA2, 0x365F9E)
    public static let link = semantic(0x315F9F, 0x99BEF4)
    public static let blue = link
    public static let blueBright = Color(hex: 0x5786C5)
    public static let artInk = Color(hex: 0x161A20)
    public static let artNavy = Color(hex: 0x202936)
    // Content types differ through layout, icon and label. Prices and channel names
    // carry information even in grayscale. Only destructive actions use warning ink.
    public static let market = inkSoft
    public static let violet = link
    public static let jade = link
    public static let jadeFill = actionFill
    public static let warmLabel = secondary
    public static let gold = secondary
    public static let dangerFill = semantic(0xB43648, 0xB3364C)
    public static let danger = semantic(0xB12C44, 0xF69CA8)
}

/// Timings are shared across tabs, text changes and small in-place gestures.
/// Callers pass nil under Reduce Motion. The system owns navigation and scrolling.
public enum UniMotion {
    public static let feedback = Animation.linear(duration: 0.12)
    public static let change = Animation.linear(duration: 0.20)
    public static let transition = Animation.linear(duration: 0.28)
}

public enum UniSpace {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
}

/// 圆角只用这几档：12 输入框与小按钮、16 按钮与小卡、18 图块、22 卡片、30 头图面板。
public enum UniRadius {
    public static let control: CGFloat = 12
    public static let button: CGFloat = 16
    public static let tile: CGFloat = 18
    public static let card: CGFloat = 22
    public static let panel: CGFloat = 30
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// 固定点数字体，只给必须返回 `Text` 的场合（例如 `Text + Text` 拼接）用；
/// 其他地方一律用会随 Dynamic Type 缩放的 `.uniFont(_:weight:)`。
public extension Font {
    static func uniTitle(_ size: CGFloat = 28) -> Font {
        .system(size: size, weight: .bold, design: .default)
    }

    static func uniBody(_ size: CGFloat = 15) -> Font {
        .system(size: size, weight: .regular, design: .default)
    }

    static func uniLabel(_ size: CGFloat = 12) -> Font {
        .system(size: size, weight: .semibold, design: .default)
    }
}

public struct UniCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    public init(padding: CGFloat = UniSpace.lg, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous)
                    .fill(UniColor.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: UniRadius.card, style: .continuous)
                    .strokeBorder(UniColor.mist.opacity(0.8), lineWidth: 0.6)
            )
    }
}
