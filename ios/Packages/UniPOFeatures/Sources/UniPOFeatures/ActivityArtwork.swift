import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

/// Only an organizer-provided image represents the event. Missing and
/// unavailable covers use a typographic placeholder, never a fake event photo.
struct ActivityArtwork: View {
    let category: String
    private var mark: String {
        switch category {
        case "LECTURE": return "quote.opening"
        case "SPORTS": return "basketball"
        case "VOLUNTEER": return "hands.sparkles"
        case "CULTURE": return "photo.on.rectangle.angled"
        case "COMPETITION": return "flag.checkered"
        case "CLASS": return "book.pages"
        default: return "calendar"
        }
    }
    var body: some View {
        UniColor.mist
            .overlay {
                GeometryReader { box in
                    Image(systemName:mark)
                        .font(.system(size:min(box.size.width,box.size.height) * 0.36,weight:.light))
                        .foregroundStyle(UniColor.secondary)
                        .frame(width:box.size.width,height:box.size.height)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

struct ActivityImage: View {
    let category: String
    let source: String?
    var body: some View {
        if let url = AppConfig.absoluteURL(source) {
            RemoteImage(url: url) { state in
                if case .success(let image) = state {
                    image.resizable().scaledToFill()
                } else if case .failure = state {
                    ActivityArtwork(category: category)
                } else {
                    UniColor.mist.overlay { UniBusy() }
                }
            }
            .clipped()
            .accessibilityHidden(true)
        } else {
            ActivityArtwork(category: category)
        }
    }
}
