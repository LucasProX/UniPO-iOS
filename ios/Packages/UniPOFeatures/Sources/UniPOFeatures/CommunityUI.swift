import SwiftUI
import UniPOCore
import UniPOUI
import UIKit
import ImageIO

enum ChannelStreamChange {
    case joined(Int64)
    case published(ChannelTopic)
    case updated(ChannelTopic)
    case deleted(ChannelTopic)

    func notify() {
        NotificationCenter.default.post(name: .channelsChanged, object: self)
    }
}

extension Notification.Name {
    static let marketChanged = Notification.Name("UniPO.marketChanged")
    static let channelsChanged = Notification.Name("UniPO.channelsChanged")
}

enum ExchangeColor {
    static let coral = UniColor.market
    static let night = UniColor.selectedFill
    static let purple = UniColor.violet
    static let green = UniColor.jade
}

struct CommunityFooter<Entry: Identifiable & Decodable>: View {
    let page: CommunityList<Entry>
    let empty: String
    var icon = "tray"
    let load: (Bool) async -> Void
    var body: some View {
        VStack(spacing: 0) {
            if page.loading {
                UniBusy().padding(24)
            } else if let error = page.error {
                UniErrorState(error) { Task { await load(page.cursor != nil) } }
            } else if page.cursor != nil {
                Button("加载更多") { Task { await load(true) } }
                    .frame(minHeight: 44)
            } else if page.fetched, page.rows.isEmpty {
                UniFeedback(empty, systemImage: icon)
            }
        }.frame(maxWidth: .infinity)
        .task(id: page.cursor) {
            if page.cursor != nil && page.error == nil { await load(true) }
        }
    }
}

struct StripPicker: View {
    let labels: [String]
    let selected: String
    var tint = UniColor.blue
    var inset: CGFloat = 16
    var revealOnOpen = false
    var textOnly = false
    var restingFill = UniColor.paper
    let pick: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var underline

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: textOnly ? 13 : 7) {
                    ForEach(labels, id: \.self) { value in
                        let chosen = value == selected
                        Button { pick(value) } label: {
                            if textOnly {
                                Text(value).uniFont(14, weight: chosen ? .semibold : .regular)
                                    .lineLimit(1).fixedSize()
                                    .foregroundStyle(chosen ? UniColor.ink : UniColor.secondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .overlay(alignment: .bottom) {
                                        if chosen {
                                            Capsule().fill(tint).frame(width: 18, height: 2.5)
                                                .matchedGeometryEffect(id: "category", in: underline)
                                                .padding(.bottom, 3)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            } else {
                                Text(value).uniFont(13, weight: chosen ? .semibold : .regular)
                                    .lineLimit(1).fixedSize()
                                    .foregroundStyle(chosen ? tint : UniColor.secondary)
                                    .padding(.horizontal, 13).padding(.vertical, 7)
                                    .background(chosen ? tint.opacity(0.11) : restingFill, in: Capsule())
                                    .frame(minHeight: 44)
                            }
                        }
                        .buttonStyle(TactileButton(scale: 0.98)).id(value)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }.padding(.horizontal, inset)
                    .animation(reduced || !textOnly ? nil : UniMotion.change, value: selected)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selected, initial: revealOnOpen) { _, new in
                guard labels.contains(new) else { return }
                if revealOnOpen { proxy.scrollTo(new,anchor:.center) }
                else { proxy.scrollTo(new) }
            }
        }
    }
}

struct CommunitySearchField: View {
    @Binding var query: String
    let placeholder: String
    var body: some View {
        UniSearchField(text: $query, prompt: placeholder)
            .onChange(of: query) { _, new in
                if new.utf16.count > 60 { query = CommunityText.searchKey(new) }
            }
    }
}

struct CampusPhotoView: View {
    let id: Int64
    var pixels = 720
    var fit = false
    /// The product pager adopts the cover's aspect without making another request.
    var onAspect: ((CGFloat) -> Void)? = nil
    @Environment(AuthStore.self) private var auth
    @State private var rendered: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    private var key: String { "\(id):\(pixels):\(auth.authenticationRevision):\(attempt)" }

    private var picture: UIImage? {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorSample.current == .market {
            return CampusSampleData.artwork[id].flatMap { UIImage(named: $0) }
        }
        #endif
        return rendered
    }

    var body: some View {
        UniColor.paper
            .overlay {
                if let rendered = picture {
                    if onAspect != nil {
                        // Extreme portrait, panorama or a different second photo. The
                        // entire original remains visible over a soft edge extension.
                        GeometryReader { frame in
                            let ratio = rendered.size.width / max(rendered.size.height, 1)
                            let slot = frame.size.width / max(frame.size.height, 1)
                            if abs(slot - ratio) > 0.025 {
                                Image(uiImage:rendered).resizable().scaledToFill()
                                    .frame(width:frame.size.width,height:frame.size.height)
                                    .clipped().blur(radius:19,opaque:true).opacity(0.34)
                                    .accessibilityHidden(true)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    Image(uiImage: rendered).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
                        .onChange(of:rendered.size, initial:true) { _, size in
                            if size.width > 0 && size.height > 0 { onAspect?(size.width / size.height) }
                        }
                } else if failed {
                    Button { attempt += 1 } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                    }.accessibilityLabel("重新加载图片")
                } else { UniBusy().controlSize(.small) }
            }
            .clipped()
            .task(id: key) {
                #if DEBUG && targetEnvironment(simulator)
                if SimulatorSample.current == .market { return }
                #endif
                let active = key
                rendered = nil
                failed = false
                do {
                    let bytes = try await APIClient.shared.communityPhoto(id, pixels: pixels)
                    guard let raw = UIImage(data: bytes) else { throw URLError(.cannotDecodeContentData) }
                    let size = CGFloat(max(pixels, 360))
                    let thumbnail = await raw.byPreparingThumbnail(ofSize: CGSize(width: size * 1.5, height: size * 1.5))
                    if active == key, !Task.isCancelled { rendered = thumbnail ?? raw }
                } catch { if !Task.isCancelled && key == active { failed = true } }
            }
    }
}

enum CampusJPEG {
    /// Decode a bounded thumbnail in its upright orientation. Re-encoding drops
    /// the original EXIF, including the location recorded by the camera.
    nonisolated static func encode(_ data: Data) throws -> Data {
        guard data.count <= 36 * 1024 * 1024, let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw URLError(.cannotDecodeContentData)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1920,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let result = UIImage(cgImage: image).jpegData(compressionQuality: 0.86),
              result.count <= 5 * 1024 * 1024 else { throw URLError(.cannotDecodeContentData) }
        return result
    }
}

struct CampusGallery: View {
    let pictures: [CommunityPhoto]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(pictures.indices, id: \.self) { i in
                    CampusPhotoView(id: pictures[i].id, pixels: 1920, fit: true)
                        .tag(i)
                }
            }.tabViewStyle(.page(indexDisplayMode: pictures.count > 1 ? .always : .never))
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.bold()).frame(width: 42, height: 42)
                    .foregroundStyle(.white).background(.black.opacity(0.45), in: Circle())
            }.accessibilityLabel("关闭图片").padding()
        }.preferredColorScheme(.dark)
    }
}
