import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

/// 帖子图片宫格。行列只由张数决定，整体尺寸由调用方给定，所以卡片高度不会因为图片多少而变化：
/// 1 张整幅；2、3 张一行；4 张 2×2；5、6 张 3×2；7 至 9 张 3×3。超过 9 张时最后一格标出剩余张数。
struct PostMediaGrid: View {
    let urls: [String]
    var spacing: CGFloat = 4
    var cornerRadius: CGFloat = UniRadius.button
    var restricted = false
    var onTap: (Int) -> Void = { _ in }

    static let maxCells = 9

    /// (列数, 行数)
    static func layout(for count: Int) -> (columns: Int, rows: Int) {
        switch count {
        case ...1: return (1, 1)
        case 2: return (2, 1)
        case 3: return (3, 1)
        case 4: return (2, 2)
        case 5, 6: return (3, 2)
        default: return (3, 3)
        }
    }

    var body: some View {
        let shown = Array(urls.prefix(Self.maxCells))
        let (columns, rows) = Self.layout(for: shown.count)
        VStack(spacing: spacing) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < shown.count {
                            cell(shown[index], index: index, extra: index == shown.count - 1 ? urls.count - shown.count : 0)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func cell(_ raw: String, index: Int, extra: Int) -> some View {
        Button { onTap(index) } label: {
            UniColor.mist
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if restricted {
                        CampusPrivateThumbnail(path:raw,pixels:720) { Image(systemName:"lock").foregroundStyle(.secondary) }
                    } else if let url = AppConfig.absoluteURL(raw) {
                        RemoteImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                            } else if case .failure = phase {
                                Image(systemName:"photo").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .overlay {
                    if extra > 0 {
                        ZStack {
                            Color.black.opacity(0.4)
                            Text("+\(extra)").uniFont(18, weight: .bold).foregroundStyle(.white)
                        }
                    }
                }
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(index + 1) 张图片，共 \(urls.count) 张")
    }
}

/// 全屏看图：左右滑切换，双指缩放、双击放大，点「关闭」退出。
struct PostImageViewer: View {
    @Environment(\.dismiss) private var dismiss
    let urls: [String]
    @State var index: Int
    var restricted = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(urls.enumerated()), id: \.offset) { offset, raw in
                    ZoomableImage(raw:raw,restricted:restricted).id(raw)
                        .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .automatic : .never))
            .ignoresSafeArea()

            HStack {
                if urls.count > 1 {
                    Text("\(index + 1) / \(urls.count)")
                        .uniFont(14, weight: .semibold)
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .padding(.vertical,7).padding(.horizontal,12)
                        .background(.black.opacity(0.6),in:Capsule())
                        .accessibilityLabel("第 \(index + 1) 张，共 \(urls.count) 张")
                }
                Spacer()
                Button { dismiss() } label: {
                    UniBarGlyph(.mediaClose)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .statusBarHidden()
    }
}

private struct ZoomableImage: View {
    let raw: String
    let restricted: Bool
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var scene
    @State private var loaded = ""
    private var identity:String {
        if !restricted { return raw }
        return "\(auth.authenticationRevision)/\(auth.profile?.id ?? 0)/\(auth.profile?.schoolId ?? 0)/\(scene == .active)/\(raw)"
    }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var frame = PhotoViewport()
    @State private var photo: UIImage?
    @State private var failed = false
    @State private var reload = 0
    @GestureState private var translation: CGSize = .zero
    @GestureState private var pinch: Pinch?

    private struct Pinch {
        let factor: CGFloat
        let at: CGPoint
    }

    var body: some View {
        GeometryReader { screen in
            Group {
                if let photo, loaded == identity {
                    canvas(photo,in:screen.size)
                } else if failed {
                    VStack(spacing:12) {
                        Label("图片暂时无法打开",systemImage:"photo").font(.body)
                        Button("重新加载") { reload += 1 }
                            .buttonStyle(UniAction(primary: true)).frame(minHeight:44)
                    }
                    .foregroundStyle(.white)
                } else {
                    UniBusy("正在加载照片").tint(.white).foregroundStyle(.white)
                }
            }
            .frame(width:screen.size.width,height:screen.size.height)
        }
        .task(id:"\(identity):\(reload)") { await load() }
        .onDisappear {
            frame = PhotoViewport()
            if restricted { photo = nil; loaded = "" }
        }
    }

    @MainActor private func load() async {
        guard !Task.isCancelled, photo == nil || loaded != identity else { return }
        let stamp = identity
        photo = nil
        loaded = ""
        failed = false
        do {
            let image: UIImage
            if restricted {
                guard scene == .active,auth.isAuthenticated,let id = MediaURL.localID(raw) else {
                    failed = true; return
                }
                let data = try await APIClient.shared.communityPhoto(id,pixels:0)
                try Task.checkCancellation()
                image = try await Task.detached(priority:.utility) {
                    try ToolImaging.decode(data,limit:4096)
                }.value
            } else {
                guard let url = AppConfig.absoluteURL(raw) else { failed = true; return }
                image = try await ImagePipeline.shared.image(for:url)
            }
            guard !Task.isCancelled, stamp == identity else { return }
            loaded = stamp
            photo = image
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func canvas(_ photo: UIImage, in screen: CGSize) -> some View {
        let image = photo.size
        let display = pinch.map { frame.scaled(by:$0.factor,at:$0.at,image:image,in:screen) }
            ?? frame.moved(by:translation,image:image,in:screen)
        let center = CGPoint(x:screen.width / 2,y:screen.height / 2)
        return Color.clear.overlay {
            Image(uiImage:photo).resizable().scaledToFit()
                .scaleEffect(display.zoom).offset(display.offset)
        }
        .clipped().contentShape(Rectangle())
        .gesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in
                    state = Pinch(factor:value.magnification,at:CGPoint(
                        x:value.startAnchor.x * screen.width, y:value.startAnchor.y * screen.height))
                }
                .onEnded { value in
                    let point = CGPoint(x:value.startAnchor.x * screen.width,y:value.startAnchor.y * screen.height)
                    frame = frame.scaled(by:value.magnification,at:point,image:image,in:screen)
                }
        )
        // At 1× the parent TabView alone handles horizontal paging.
        .gesture(
            DragGesture()
                .updating($translation) { value, state, _ in state = value.translation }
                .onEnded { value in
                    if pinch == nil { frame = frame.moved(by:value.translation,image:image,in:screen) }
                },
            including:frame.zoom > 1 ? .all : .subviews
        )
        .onTapGesture(count:2,coordinateSpace:.local) { point in
            withAnimation(reduced ? nil : UniMotion.transition) {
                frame = frame.toggled(at:point,image:image,in:screen)
            }
        }
        .onChange(of:screen) { _,size in frame = frame.fitted(image:image,in:size) }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("照片")
        .accessibilityValue("缩放至百分之\(Int(display.zoom * 100))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: frame = frame.scaled(by:1.5,at:center,image:image,in:screen)
            case .decrement: frame = frame.scaled(by:1 / 1.5,at:center,image:image,in:screen)
            @unknown default: break
            }
        }
        .accessibilityAction(named:"还原大小") { frame = PhotoViewport() }
    }
}
struct ImageViewerTarget: Identifiable {
    let urls: [String]
    let index: Int
    var restricted = false
    let id = UUID()
}
