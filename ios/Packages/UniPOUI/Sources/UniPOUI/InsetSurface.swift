import SwiftUI
import UIKit

/// Saturated tones belong to the artwork. Text uses its own contrast pair.
public enum UniInsetAccent: Sendable, Equatable {
    case graphite, peach, aqua, rose, sun, neutral

    public var ink: Color {
        switch self {
        case .graphite: return UniColor.link
        case .peach: return Self.ink(light: 0xA33B10, dark: 0xFFB391)
        case .aqua: return Self.ink(light: 0x00617A, dark: 0x80E3FA)
        case .rose: return Self.ink(light: 0xAE2355, dark: 0xFFA9CA)
        case .sun: return Self.ink(light: 0x894800, dark: 0xFFCC76)
        case .neutral: return UniColor.secondary
        }
    }

    private static func ink(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(value >> 16 & 255) / 255,
                           green: CGFloat(value >> 8 & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }

    public var bright: Color {
        switch self {
        case .graphite: return Color(hex: 0x444449)
        case .peach: return Color(hex: 0xFF7851)
        case .aqua: return Color(hex: 0x11BDE0)
        case .rose: return Color(hex: 0xFE558D)
        case .sun: return Color(hex: 0xFFA331)
        case .neutral: return Color(hex: 0x929298)
        }
    }

    public var highlight: Color {
        switch self {
        case .graphite: return Color(hex: 0x88888B)
        case .peach: return Color(hex: 0xFFBA74)
        case .aqua: return Color(hex: 0x68E5EC)
        case .rose: return Color(hex: 0xFF99AF)
        case .sun: return Color(hex: 0xFFDB71)
        case .neutral: return Color(hex: 0xC8C8CC)
        }
    }

    public var illustration: LinearGradient {
        LinearGradient(colors: [highlight, bright], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct InsetSurface: ViewModifier {
    let accent: UniInsetAccent
    let radius: CGFloat
    let highlighted: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var dark: Bool { scheme == .dark }
    private var strong: Bool { contrast == .increased }
    private var fill: LinearGradient {
        let top = Color(hex: dark ? 0x333334 : 0xFFFEFD)
        let base = Color(hex: dark ? 0x262628 : 0xFFF9F2)
        return LinearGradient(colors: [top, base], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var rim: LinearGradient {
        let light = Color.white.opacity(dark ? 0.19 : 1)
        let shade = dark ? Color.white.opacity(0.035) : Color(hex: 0x9C6D53).opacity(0.13)
        let edge = strong ? [UniColor.tertiary, UniColor.tertiary] : [light, shade]
        return LinearGradient(colors: edge, startPoint: .top, endPoint: .bottom)
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shadow = highlighted ? accent.bright : (dark ? Color.black : Color(hex: 0x703E21))
        let shadowStrength = highlighted ? (dark ? 0.27 : 0.19) : (dark ? 0.21 : 0.085)
        // Apply elevation only to the silhouette. Shadows on the whole content
        // otherwise darken text, face thumbnails and the empty areas of symbols.
        return content.background {
            shape.fill(fill)
                .shadow(color: shadow.opacity(shadowStrength), radius: highlighted ? 10 : 6, y: highlighted ? 5 : 3)
                .shadow(color: shadow.opacity(dark ? 0.16 : 0.048), radius: 1.1, y: 1)
                .overlay {
                    shape.fill(RadialGradient(colors: [accent.bright.opacity(dark ? 0.12 : 0.075), .clear],
                                              center: .topLeading, startRadius: 0, endRadius: 126))
                }
                .overlay { shape.strokeBorder(rim, lineWidth: strong ? 1.25 : 0.8) }
                .overlay {
                    if highlighted {
                        shape.fill(accent.illustration).opacity(strong ? 0.035 : 0.11)
                            .overlay { shape.strokeBorder(accent.bright.opacity(0.32), lineWidth: 1) }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

public extension View {
    /// Adds a solid relief surface without changing layout, hit targets or clipping.
    func uniInsetCard(_ accent: UniInsetAccent = .graphite, radius: CGFloat = UniRadius.card,
                      highlighted: Bool = false) -> some View {
        modifier(InsetSurface(accent: accent, radius: radius, highlighted: highlighted))
    }
}

public struct UniInsetIcon: View {
    private let symbol: String
    private let accent: UniInsetAccent
    private let size: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ systemName: String, accent: UniInsetAccent, size: CGFloat = 42) {
        self.symbol = systemName
        self.accent = accent
        self.size = size
    }

    public var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.325, style: .continuous)
        ZStack {
            tile.fill(accent.illustration)
                .shadow(color: accent.bright.opacity(0.22), radius: size * 0.075, y: size * 0.055)
            tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.67), .clear],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: size * 0.445, weight: .semibold))
                .foregroundStyle(contrast == .increased ? UniColor.artInk : Color.white)
                .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
