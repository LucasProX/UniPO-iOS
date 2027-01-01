import SwiftUI
import UniPOCore
import UniPOUI

/// One stable way to reach every category, even with the keyboard open.
struct PostCardControls: View {
    let includeTasks: Bool
    @Binding var target: PostCardTarget
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 0) {
            UniMenu {
                ForEach(PostCardTarget.Group.allCases) { group in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.rawValue).uniFont(12, weight: .semibold)
                            .foregroundStyle(UniColor.secondary)
                            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.choices(includeTasks: includeTasks)) { choice in
                            UniMenuOption {
                                target = choice
                            } label: {
                                Label(choice.title, systemImage: choice == target ? "checkmark" : choice.symbol)
                            }
                            .accessibilityAddTraits(choice == target ? .isSelected : [])
                        }
                    }
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "square.grid.2x2").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("全部类型")
                        if size.isAccessibilitySize {
                            Text(target.title).font(.footnote).foregroundStyle(UniColor.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    if size.isAccessibilitySize { Spacer(minLength: 0) }
                    Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, size.isAccessibilitySize ? 8 : 0)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("全部类型")
            .accessibilityValue(target.title)
            .accessibilityIdentifier("compose.card.types")
            .layoutPriority(1)
            if !size.isAccessibilitySize {
                Divider().frame(height: 18)
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(PostCardTarget.choices(includeTasks: includeTasks)) { choice in
                                typeButton(choice).id(choice)
                            }
                        }.padding(.horizontal, 10)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { scroll.scrollTo(target) }
                    .onChange(of: target) { _, choice in
                        withAnimation(reduced ? nil : UniMotion.change) {
                            scroll.scrollTo(choice, anchor: .center)
                        }
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: target)
    }

    private func typeButton(_ choice: PostCardTarget) -> some View {
        let active = choice == target
        return Button { target = choice } label: {
            Text(choice.title)
                .font(.subheadline.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? UniColor.link : Color.primary)
                .fixedSize().padding(.horizontal, 12).padding(.vertical, 7)
                .background(active ? UniColor.blue.opacity(0.12) : Color.clear, in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale: 0.97))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private extension PostCardTarget {
    var symbol: String {
        switch self {
        case .site(.post): return "text.bubble"
        case .site(.poll): return "chart.bar"
        case .site(.market): return "bag"
        case .site(.cat): return "pawprint"
        case .site(.dish): return "fork.knife"
        case .site(.place): return "map"
        case .site(.circle): return "person.3"
        case .site(.discussion): return "bubble.left.and.bubble.right"
        case .site(.file): return "doc"
        case .site(.guide): return "book"
        case .site(.practice): return "pencil.line"
        case .activity: return "calendar"
        case .task: return "checklist"
        }
    }
}

struct PostCardSearch: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($focused)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .onSubmit { focused = false }
                .accessibilityIdentifier("compose.card.search")
            if !text.isEmpty {
                Button { text = "" } label: {
                    UniBarGlyph(.clear).frame(width: 44, height: 44).contentShape(Rectangle())
                }.foregroundStyle(.secondary).accessibilityLabel("清空关键词")
            }
        }
        .padding(.leading, 12).padding(.trailing, text.isEmpty ? 12 : 0).frame(minHeight: 44)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .padding(.horizontal, 16)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { focused = false }
            }
        }
        .onChange(of: phase) { _, next in if next != .active { focused = false } }
    }
}
