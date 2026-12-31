import SwiftUI
import ImageIO
import UIKit
import UniPOCore
import UniPOUI

/// Shared by the owner's page and the public profile, so a saved photo looks the same to visitors.
struct ProfileBackdrop: View {
    let url: String?
    var local: UIImage? = nil
    var preview = false

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment:.top) {
                UniColor.paper
                if let local {
                    cover(Image(uiImage:local), in:geometry.size)
                } else if let imageURL=AppConfig.absoluteURL(url), url?.isEmpty == false {
                    RemoteImage(url:imageURL) { phase in
                        if case .success(let image)=phase { cover(image,in:geometry.size) }
                        else { defaultBackdrop }
                    }
                } else { defaultBackdrop }
            }
            .frame(width:geometry.size.width,height:geometry.size.height).clipped()
        }.accessibilityHidden(true)
    }

    private func cover(_ image:Image, in size:CGSize) -> some View {
        let height = size.width / BannerFrame.Format.profile.aspect
        return image.resizable().scaledToFill().frame(width:size.width,height:height).clipped()
            .overlay {
                if !preview {
                    LinearGradient(stops:[
                        .init(color:UniColor.paper.opacity(0.75),location:0),
                        .init(color:UniColor.paper.opacity(0.55),location:0.19),
                        .init(color:UniColor.paper.opacity(0.82),location:0.44),
                        .init(color:UniColor.paper.opacity(0.96),location:0.82),
                        .init(color:UniColor.paper,location:1)
                    ],startPoint:.top,endPoint:.bottom)
                    LinearGradient(colors:[.clear,UniColor.paper.opacity(0.36),UniColor.paper.opacity(0.52)],
                                   startPoint:.leading,endPoint:.trailing)
                }
            }
            .frame(width:size.width,height:size.height,alignment:.top)
    }

    private var defaultBackdrop: some View {
        campusPhoto
            .saturation(0.58)
            .overlay {
                if !preview {
                    LinearGradient(stops: [
                        .init(color: UniColor.surface.opacity(0.83), location: 0),
                        .init(color: UniColor.surface.opacity(0.58), location: 0.29),
                        .init(color: UniColor.surface.opacity(0.20), location: 0.55),
                        .init(color: UniColor.surface.opacity(0.89), location: 0.84),
                        .init(color: UniColor.surface, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: [UniColor.surface.opacity(0.78), UniColor.surface.opacity(0.7), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                }
            }
    }

    private var campusPhoto: some View {
        Color.clear.overlay {
            #if DEBUG && UNIPO_PERSONAL
            if TrialEnvironment.shared.offline, let url = AppConfig.absoluteURL("sample:lakewalk") {
                RemoteImage(url: url) { phase in
                    if case .success(let photo) = phase { photo.resizable().scaledToFill() }
                    else { lake }
                }
            } else { lake }
            #else
            lake
            #endif
        }
        .clipped()
    }

    private var lake: some View { Image("scene_lake").resizable().scaledToFill() }
}

struct ProfileSegmentedControl: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Namespace private var slider
    @Binding private var selection: Int
    private let titles: [String]
    private let counts: [Int]

    init(selection: Binding<Int>, titles: [String], counts: [Int] = []) {
        _selection = selection
        self.titles = titles
        self.counts = counts
    }

    var body: some View {
        Group {
            if dynamicTypeSize >= .xxLarge || titles.count > 3 {
                ScrollView(.horizontal) { labels.fixedSize(horizontal: true, vertical: false) }
                    .scrollIndicators(.hidden)
            } else { labels }
        }
    }

    private var labels: some View {
        HStack(spacing: 12) {
            ForEach(titles.indices, id: \.self) { index in
                Button {
                    guard selection != index else { return }
                    withAnimation(reduceMotion ? nil : UniMotion.change) { selection = index }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(titles[index])
                            .uniFont(15, weight: selection == index ? .semibold : .regular)
                        if counts.indices.contains(index), counts[index] > 0 {
                            Text("\(counts[index])").uniFont(12, weight: .medium).monospacedDigit()
                        }
                    }
                    .foregroundStyle(selection == index ? UniColor.ink : UniColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(alignment: .bottom) {
                        if selection == index {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(UniColor.link).frame(width: 22, height: 3)
                                .matchedGeometryEffect(id: "profile-selection", in: slider)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == index ? .isSelected : [])
                .accessibilityIdentifier("profile.tab.\(index)")
            }
        }
    }
}

enum ProfileBackgroundImage {
    enum Failure: LocalizedError {
        case tooLarge, unsupported
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "图片较大，请选择小于 25MB 的图片"
            case .unsupported: return "这张图片暂时无法处理，请换一张试试"
            }
        }
    }

    /// Decode a thumbnail instead of materialising the full camera image in memory.
    static func jpegData(from data: Data) throws -> Data {
        guard data.count <= 25 * 1024 * 1024 else { throw Failure.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw Failure.unsupported }
        let image = UIImage(cgImage: thumbnail)
        for quality in [0.86, 0.72, 0.58] {
            if let result = image.jpegData(compressionQuality: quality), result.count <= 5 * 1024 * 1024 {
                return result
            }
        }
        throw Failure.tooLarge
    }
}
