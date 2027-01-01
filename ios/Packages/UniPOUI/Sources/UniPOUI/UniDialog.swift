import SwiftUI

/// Keep the call site's source bindings, payload, validation and roles intact.
/// Builders run only for a visible dialog, including when the payload changes.
public extension View {
    func uniAlert<A: View>(_ title: String, isPresented: Binding<Bool>,
                           @ViewBuilder actions: () -> A) -> some View {
        uniAlert(title, isPresented: isPresented, actions: actions, message: { EmptyView() })
    }

    func uniAlert<A: View, M: View>(_ title: String, isPresented: Binding<Bool>,
                                    @ViewBuilder actions: () -> A,
                                    @ViewBuilder message: () -> M) -> some View {
        uniCommandLayer(isPresented, kind: .alert) {
            DialogPanel(title: title, allowsDismiss: false, actions: actions(), message: message())
        }
    }

    func uniAlert<T, A: View, M: View>(_ title: String, isPresented: Binding<Bool>, presenting data: T?,
                                       @ViewBuilder actions: (T) -> A,
                                       @ViewBuilder message: (T) -> M) -> some View {
        uniCommandLayer(whenAvailable(isPresented, data != nil), kind: .alert) {
            if let data {
                DialogPanel(title: title, allowsDismiss: false, actions: actions(data), message: message(data))
            }
        }
    }

    func uniConfirmationDialog<A: View>(_ title: String, isPresented: Binding<Bool>,
                                         titleVisibility: Visibility = .automatic,
                                         @ViewBuilder actions: () -> A) -> some View {
        uniConfirmationDialog(title, isPresented: isPresented, titleVisibility: titleVisibility,
                              actions: actions, message: { EmptyView() })
    }

    func uniConfirmationDialog<A: View, M: View>(_ title: String, isPresented: Binding<Bool>,
                                                  titleVisibility: Visibility = .automatic,
                                                  @ViewBuilder actions: () -> A,
                                                  @ViewBuilder message: () -> M) -> some View {
        uniCommandLayer(isPresented, kind: .confirmation) {
            DialogPanel(title: titleVisibility == .hidden ? nil : title, allowsDismiss: true,
                        actions: actions(), message: message())
        }
    }

    func uniConfirmationDialog<T, A: View>(_ title: String, isPresented: Binding<Bool>,
                                            titleVisibility: Visibility = .automatic, presenting data: T?,
                                            @ViewBuilder actions: (T) -> A) -> some View {
        uniConfirmationDialog(title, isPresented: isPresented, titleVisibility: titleVisibility,
                              presenting: data, actions: actions, message: { _ in EmptyView() })
    }

    func uniConfirmationDialog<T, A: View, M: View>(_ title: String, isPresented: Binding<Bool>,
                                                     titleVisibility: Visibility = .automatic, presenting data: T?,
                                                     @ViewBuilder actions: (T) -> A,
                                                     @ViewBuilder message: (T) -> M) -> some View {
        uniCommandLayer(whenAvailable(isPresented, data != nil), kind: .confirmation) {
            if let data {
                DialogPanel(title: titleVisibility == .hidden ? nil : title, allowsDismiss: true,
                            actions: actions(data), message: message(data))
            }
        }
    }

    private func whenAvailable(_ flag: Binding<Bool>, _ available: Bool) -> Binding<Bool> {
        Binding(get: { available && flag.wrappedValue }, set: { flag.wrappedValue = $0 })
    }
}

/// Outside taps on confirmation panels and the VoiceOver escape gesture
/// follow the explicit Cancel action, including any caller-owned cleanup.
final class DialogCancellation: ObservableObject {
    var action: (() -> Void)?
}

private struct DialogPanel<Actions: View, Message: View>: View {
    let title: String?
    let allowsDismiss: Bool
    let actions: Actions
    let message: Message
    @State private var hasCancel = false
    @Environment(\.acceptMenuChoice) private var select

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 9) {
                if let title, !title.isEmpty {
                    Text(title)
                        .uniFont(18, weight: .semibold)
                        .foregroundStyle(UniColor.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                message.uniFont(15).foregroundStyle(UniColor.secondary)
            }
            .multilineTextAlignment(.center)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            VStack(spacing: 8) {
                actions
                    .buttonStyle(UniCommandAction(dialog: true))
                if allowsDismiss, !hasCancel {
                    Button("取消", role: .cancel) { select({}) }
                        .buttonStyle(DialogPress())
                }
            }
            .onPreferenceChange(HasCancel.self) { hasCancel = $0 }
        }
        .lineLimit(nil)
        .padding(.top, 24)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }
}

private struct HasCancel: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        let next = nextValue()
        value = value || next
    }
}

/// The original button is still responsible for what happens. A single
/// selection removes this layer before the source opens another destination.
struct UniCommandAction: PrimitiveButtonStyle {
    @Environment(\.acceptMenuChoice) private var select
    @EnvironmentObject private var cancellation: DialogCancellation
    let dialog: Bool

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: configuration.role) {
            select { configuration.trigger() }
        } label: {
            configuration.label
        }
        if dialog {
            button.buttonStyle(DialogPress())
                .preference(key: HasCancel.self, value: configuration.role == .cancel)
                .onAppear {
                    if configuration.role == .cancel { cancellation.action = { configuration.trigger() } }
                }
                .onDisappear {
                    if configuration.role == .cancel { cancellation.action = nil }
                }
        } else {
            button.buttonStyle(OptionPress())
        }
    }
}

private struct DialogPress: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        let secondary = configuration.role == .cancel
        let destructive = configuration.role == .destructive
        let color = secondary ? UniColor.paper : (destructive ? UniColor.dangerFill : UniColor.actionFill)
        return configuration.label
            .uniFont(16, weight: secondary ? .medium : .semibold)
            .foregroundStyle(secondary ? UniColor.inkSoft : (destructive ? Color.white : UniColor.actionInk))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduced ? 0.985 : 1)
            .opacity(!enabled ? 0.48 : configuration.isPressed ? 0.76 : 1)
            .animation(reduced ? nil : UniMotion.feedback, value: configuration.isPressed)
    }
}
