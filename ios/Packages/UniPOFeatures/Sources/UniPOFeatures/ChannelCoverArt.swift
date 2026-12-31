import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

/// A school-bound cover never enters the public image pipeline. Recheck the
/// circle ID and the viewer every time the row comes back into view.
struct ChannelCoverArt<Fallback:View>: View {
    let target: CircleCover?
    let pixels: Int
    @ViewBuilder let fallback: () -> Fallback
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var photo: UIImage?
    @State private var loaded = ""
    @State private var generation = UUID()

    private var scope:String {
        "\(auth.circleAccessScope):\(phase == .active):\(target?.circle ?? 0):\(target?.media ?? 0):\(pixels)"
    }

    var body: some View {
        Color.clear.overlay {
            if loaded == scope, let photo {
                Image(uiImage:photo).resizable().scaledToFill().transition(.opacity)
            } else {
                fallback().saturation(0.74)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id:scope) {
            hide()
            guard let target, auth.isAuthenticated, !auth.resolvingCircleAccess, phase == .active else { return }
            let ticket = generation
            let requested = scope
            let size = pixels
            do {
                let data = try await APIClient.shared.circleCover(target,pixels:size)
                try Task.checkCancellation()
                let value = try await Task.detached(priority:.utility) {
                    try ToolImaging.decode(data,limit:Int(Double(size) * CircleCover.aspect))
                }.value
                guard !Task.isCancelled, ticket == generation, scope == requested else { return }
                withAnimation(reduceMotion ? nil : UniMotion.change) {
                    photo = value
                    loaded = requested
                }
            } catch { /* Keep only the local fallback when the cover is unavailable. */ }
        }
        .onChange(of:phase) { _,next in if next != .active { hide() } }
        .onDisappear { hide() }
    }

    private func hide() {
        generation = UUID()
        loaded = ""
        photo = nil
    }
}
