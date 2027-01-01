import SwiftUI

/// A single editing control for both page headers and inline search.
/// The owning screen decides how to normalize, debounce and submit its query.
public struct UniSearchField: View {
    @Binding private var text: String
    private let prompt: String
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .subheadline) private var lensSize: CGFloat = 17

    private let fold: CGFloat
    private let caption: String?
    @Environment(\.dynamicTypeSize) private var type

    public init(text: Binding<String>, prompt: String, fold: CGFloat = 0, caption: String? = nil) {
        self._text = text
        self.prompt = prompt
        self.fold = fold
        self.caption = caption
    }

    private var outline: Color {
        if focused { return UniColor.link }
        return contrast == .increased ? UniColor.secondary : .clear
    }

    public var body: some View {
        if let caption {
            field.uniScrollSearch(fold, active: focused || !text.isEmpty || type.isAccessibilitySize,
                                  caption: caption) {
                withAnimation(reduced ? nil : UniMotion.expand) { focused = true }
            }
            .animation(reduced ? nil : UniMotion.expand, value: focused)
        } else {
            field
        }
    }

    private var field: some View {
        HStack(spacing: 0) {
            if caption == nil { lens }
            else { Color.clear.frame(width: 44, height: 44).contentShape(Rectangle()).onTapGesture { focused = true } }
            editor
            if !text.isEmpty { clearButton }
        }
        .background {
            RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous)
                .fill(UniColor.paper)
                .overlay {
                    RoundedRectangle(cornerRadius: UniRadius.control, style: .continuous)
                        .strokeBorder(outline, lineWidth: contrast == .increased ? 1.5 : 1)
                }
                .padding(.vertical, 2)
                .animation(reduced ? nil : UniMotion.feedback, value: focused)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { focused = false }
    }

    private var lens: some View {
        SearchLens()
            .stroke(focused ? UniColor.link : UniColor.secondary,
                    style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            .frame(width: min(lensSize, 22), height: min(lensSize, 22))
            .padding(.leading, 12).padding(.trailing, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            .accessibilityHidden(true)
    }

    private var editor: some View {
        let hint = contrast == .increased ? UniColor.inkSoft : UniColor.secondary
        // Let the text system hide its prompt during IME composition. The
        // compact fallback is only drawn before editing so it cannot cover marked text.
        return TextField("", text: $text, prompt: focused ? Text(prompt).foregroundColor(hint) : nil)
            .textFieldStyle(.plain)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused($focused)
            .onSubmit { focused = false }
            .accessibilityLabel(Text(prompt))
            .foregroundStyle(UniColor.ink)
            .tint(UniColor.link)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { _ in
                if !focused { focused = true }
            })
            .overlay(alignment: .leading) {
                if text.isEmpty && !focused {
                    ViewThatFits(in: .horizontal) {
                        Text(prompt).fixedSize()
                        Text("搜索").lineLimit(1)
                    }
                    .foregroundStyle(hint)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .uniFont(15)
            .padding(.trailing, text.isEmpty ? 12 : 0)
    }

    private var clearButton: some View {
        Button { text = "" } label: {
            ZStack {
                Circle().fill(UniColor.secondary).frame(width: 17, height: 17)
                ForEach([-45.0, 45.0], id: \.self) { angle in
                    Capsule().fill(UniColor.surface).frame(width: 9, height: 1.6)
                        .rotationEffect(.degrees(angle))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.94))
        .accessibilityLabel("清空搜索")
    }
}

private struct SearchLens: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 18
        var path = Path()
        path.addEllipse(in: CGRect(x: unit, y: unit, width: 12 * unit, height: 12 * unit))
        path.move(to: CGPoint(x: 11.3 * unit, y: 11.3 * unit))
        path.addLine(to: CGPoint(x: 17 * unit, y: 17 * unit))
        return path
    }
}

public extension View {
    /// Keep filters and scroll content below the field, including at large text sizes.
    func uniSearchBar(text: Binding<String>, prompt: String) -> some View {
        VStack(spacing: 0) {
            UniSearchField(text: text, prompt: prompt)
                .padding(.horizontal, 16).padding(.vertical, 3)
                .background(UniColor.surface)
            self
        }
    }
}
