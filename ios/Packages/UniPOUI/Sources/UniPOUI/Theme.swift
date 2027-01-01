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
    public static let ink = semantic(0x1B1B1D, 0xFAFAFB)
    public static let inkSoft = semantic(0x303033, 0xE7E7E9)
    public static let surface = semantic(0xFFFFFF, 0x1E1E20)
    public static let paper = semantic(0xF7F7F8, 0x111112)
    public static let mist = semantic(0xEEEEF0, 0x363639)
    public static let secondary = semantic(0x525255, 0xCBCBCE)
    public static let tertiary = semantic(0x69696E, 0xB3B3B8)
    // Always use the paired ink on the filled surface, including progress and symbols.
    public static let actionFill = semantic(0x242426, 0xF4F4F5)
    public static let actionInk = semantic(0xFFFFFF, 0x202023)
    public static let selectedFill = actionFill
    public static let link = semantic(0x242426, 0xF4F4F5)
    public static let sentBubble = semantic(0xF0F0F2, 0x333338)
    public static let sentInk = semantic(0x202023, 0xFAFAFB)
    public static let blue = link
    public static let blueBright = Color(hex: 0xFFBD70)
    public static let artInk = Color(hex: 0x1C1C1E)
    public static let artNavy = Color(hex: 0x29292C)
    // Semantic accents are confined to interactions and the small state marks on an item.
    public static let heart = semantic(0xEA364F, 0xFF667F)
    public static let saved = semantic(0xEEA800, 0xFFD052)
    public static let shared = semantic(0x149DDD, 0x67CEFF)
    public static let heartCount = semantic(0xC22444, 0xFF8094)
    public static let savedCount = semantic(0x926300, 0xFFCF51)
    public static let shareCount = semantic(0x0079AD, 0x7CD6FF)
    public static let foundItem = semantic(0xEC7710, 0xFFAF5C)
    public static let foundLabel = semantic(0xA14D03, 0xFFBF7C)
    public static let returnedItem = semantic(0x078459, 0x65DEA7)
    public static let market = inkSoft
    public static let violet = link
    public static let jade = semantic(0x006C83, 0x65E1F7)
    public static let jadeFill = semantic(0x00748C, 0x00718A)
    public static let warmLabel = semantic(0x9F4522, 0xFFBC97)
    public static let gold = semantic(0x92500C, 0xFFD797)
    public static let dangerFill = semantic(0xB43648, 0xB3364C)
    public static let danger = semantic(0xB12C44, 0xF69CA8)
}

/// Timings are shared across tabs, text changes and small in-place gestures.
/// Callers pass nil under Reduce Motion. The system owns navigation and scrolling.
public enum UniMotion {
    public static let feedback = Animation.linear(duration: 0.12)
    public static let press = Animation.timingCurve(0.22, 0.72, 0.32, 1, duration: 0.085)
    public static let release = Animation.spring(duration: 0.26, bounce: 0.12)
    public static let change = Animation.linear(duration: 0.20)
    public static let transition = Animation.timingCurve(0.23, 0.92, 0.26, 1, duration: 0.32)
    public static let expand = Animation.timingCurve(0.2, 0.90, 0.22, 1, duration: 0.40)
    public static let fold = Animation.timingCurve(0.38, 0.05, 0.24, 1, duration: 0.26)
    public static let settle = Animation.spring(duration: 0.34, bounce: 0.14)
    public static func entry(_ index: Int) -> Animation {
        expand.delay(0.042 * Double(min(max(0, index), 6)))
    }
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
