import SwiftUI
import UniPOCore

/// In-memory, permission-checked thumbnail. A stale URL or a denied read falls back to the illustration.
struct CampusPrivateThumbnail<Placeholder: View>: View {
    let path: String?
    var pixels: Int = 360
    @ViewBuilder let placeholder: () -> Placeholder
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var painted: UIImage?
    @State private var loadedKey = ""
    private var key: String {
        "\(auth.authenticationRevision)/\(auth.profile?.id ?? 0)/\(auth.profile?.schoolId ?? 0)/\(phase == .active)/\(path ?? "")/\(pixels)"
    }

    var body: some View {
        Color.clear.overlay {
            if loadedKey == key, let painted {
                Image(uiImage:painted).resizable().scaledToFill()
            } else {
                placeholder()
            }
        }
        .clipped()
        .task(id:key) {
            let stamp = key
            loadedKey = ""
            painted = nil
            guard phase == .active, auth.isAuthenticated, let mediaID = MediaURL.localID(path) else { return }
            do {
                let data = try await APIClient.shared.communityPhoto(mediaID,pixels:pixels)
                try Task.checkCancellation()
                let limit = pixels
                let value = try await Task.detached(priority:.utility) { try ToolImaging.decode(data,limit:limit) }.value
                guard !Task.isCancelled, stamp == key else { return }
                painted = value
                loadedKey = stamp
            } catch { /* Missing or no longer authorized. Do not retain the previous subject. */ }
        }
        .onDisappear { painted = nil; loadedKey = "" }
    }
}
