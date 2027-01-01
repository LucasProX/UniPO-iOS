import SwiftUI
import UniPOUI

/// Keep related fields in one optical group. Nothing covers the keyboard or
/// intercepts selection, VoiceOver, or a sheet presented by a child control.
struct WritingSurface<Content:View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment:.leading, spacing:16) { content() }
                .frame(maxWidth:650, alignment:.leading)
                .padding(.horizontal, size.isAccessibilitySize ? 12 : 16)
                .padding(.top,12).padding(.bottom,42)
                .frame(maxWidth:.infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(UniColor.paper.ignoresSafeArea())
        .foregroundStyle(UniColor.ink)
        .textFieldStyle(.plain)
        .tint(UniColor.link)
    }
}

struct WritingCard<Content:View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorSchemeContrast) private var contrast
    let accent: UniInsetAccent?
    let content: Content

    init(_ accent: UniInsetAccent? = nil, @ViewBuilder content: () -> Content) {
        self.accent = accent
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius:22,style:.continuous)
        let fields = VStack(alignment:.leading, spacing:14) { content }
            .frame(maxWidth:.infinity, alignment:.leading)
            .padding(size.isAccessibilitySize ? 14 : 18)
        if let accent {
            fields.uniInsetCard(accent,radius:22)
        } else {
            fields.background(shape.fill(UniColor.surface))
                .overlay(shape.strokeBorder(UniColor.tertiary.opacity(contrast == .increased ? 1 : 0.065),lineWidth:1))
        }
    }
}

struct WritingLabel: View {
    let symbol: String
    let text: String
    let tone: UniInsetAccent

    init(_ symbol: String, _ text: String, _ tone: UniInsetAccent = .graphite) {
        self.symbol = symbol
        self.text = text
        self.tone = tone
    }

    var body: some View {
        HStack(spacing:8) {
            Image(systemName:symbol).font(.body.weight(.semibold))
                .foregroundStyle(tone == .graphite ? UniColor.inkSoft : tone.bright).accessibilityHidden(true)
            Text(text).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal:false,vertical:true)
        }.accessibilityElement(children:.combine).accessibilityAddTraits(.isHeader)
    }
}
