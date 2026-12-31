import SwiftUI
import UniPOCore

private struct ChatCover: ViewModifier {
    @Environment(ChatCovers.self) private var covers: ChatCovers?
    @State private var token = UUID()
    @State private var registered: ChatCovers?
    var shown: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { register() }
            .onChange(of:covers.map(ObjectIdentifier.init)) { _,_ in register() }
            .onChange(of:shown) { _,current in registered?.set(token,shown:current) }
            .onDisappear { registered?.set(token,shown:false); registered = nil }
    }

    private func register() {
        if registered !== covers {
            registered?.set(token,shown:false)
            registered = covers
        }
        registered?.set(token,shown:shown)
    }
}

extension View {
    func coversChat(_ presented: Bool) -> some View {
        modifier(ChatCover(shown:presented))
    }
}
