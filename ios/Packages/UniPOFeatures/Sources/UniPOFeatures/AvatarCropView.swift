import SwiftUI
import PhotosUI
import UIKit
import UniPOUI
import UniPOCore

struct CropImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// 方形裁剪 + 圆形预览；输出 800x800 图像，上传后由 UniAvatar 圆形展示。
struct AvatarCropView: View {
    let image: UIImage
    let onCancel: () -> Void
    let onCrop: (UIImage) -> Void

    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var cropSide: CGFloat = 300
    @GestureState private var dragging = false

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let compact = geo.size.width > geo.size.height && geo.size.width >= 440
                let side = max(1, compact ? min(geo.size.width * 0.52, geo.size.height - 30)
                                          : min(geo.size.width - 48, geo.size.height - 164))
                let layout = compact ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(spacing: 22))
                ZStack {
                    Color.black.ignoresSafeArea()
                    layout {
                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: side, height: side)
                                .scaleEffect(zoom)
                                .offset(offset)
                                .frame(width: side, height: side)
                                .clipped()
                                .clipShape(Circle())
                                .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
                                .contentShape(Circle())
                                .gesture(dragGesture(side: side))
                                .simultaneousGesture(magnifyGesture(side: side))
                        }
                        .frame(width: side, height: side)
                        .accessibilityLabel("头像预览")
                        VStack(spacing: 16) {
                            Text("双指缩放 · 拖动调整位置")
                                .uniFont(12)
                                .foregroundStyle(.white.opacity(0.75))
                                .multilineTextAlignment(.center)
                            UniRangeControl(value: $zoom, in: 1...4, onEditingChanged: { editing in
                                if !editing { baseZoom = zoom; clampOffset(side: side) }
                            })
                                .tint(.white)
                                .accessibilityLabel("头像缩放")
                                .accessibilityValue("\(Int(zoom * 100))%")
                                .onChange(of: zoom) { _, _ in clampOffset(side: side) }
                            Button("复位") {
                                zoom = 1; baseZoom = 1; offset = .zero; baseOffset = .zero
                            }
                            .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 44)
                        }
                        .padding(.horizontal, compact ? 0 : 22)
                    }
                    .padding(.horizontal, 18)
                }
                .onAppear { cropSide = side }
                .onChange(of: side) { old, current in
                    let scale = current / max(old, 1)
                    offset = CGSize(width: offset.width * scale, height: offset.height * scale)
                    baseZoom = zoom
                    cropSide = current
                    clampOffset(side: current)
                }
            }
            .navigationTitle("调整头像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement: .topBarLeading) {
                    Button("取消") { onCancel() }
                        .foregroundStyle(.white.opacity(0.75))
                }
                UniTopItem(placement: .topBarTrailing) {
                    Button("使用") { onCrop(render(side: cropSide)) }
                        .fontWeight(.bold)
                        .foregroundStyle(.white)
                }
            }
            // The canvas already extends under the bar. A second opaque layer
            // would cover the system's navigation material on iOS 26.
            .tint(.white)
        }
        .preferredColorScheme(.dark)
    }

    private func dragGesture(side: CGFloat) -> some Gesture {
        DragGesture()
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                let p = CGSize(width: baseOffset.width + value.translation.width,
                               height: baseOffset.height + value.translation.height)
                offset = PortraitFrame.clamp(p, image:image.size, side:side, zoom:zoom)
            }
            .onEnded { _ in baseOffset = offset }
    }

    private func magnifyGesture(side: CGFloat) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                zoom = min(4, max(1, baseZoom * value))
            }
            .onEnded { _ in
                baseZoom = zoom
                clampOffset(side: side)
            }
    }

    private func clampOffset(side: CGFloat) {
        offset = PortraitFrame.clamp(offset, image:image.size, side:side, zoom:zoom)
        // DragGesture.translation is cumulative. Pinching must not add the same drag twice.
        if !dragging { baseOffset = offset }
    }

    private func render(side: CGFloat) -> UIImage {
        let output = CGSize(width: 800, height: 800)
        let baseScale = max(output.width / image.size.width, output.height / image.size.height)
        let drawSize = CGSize(width: image.size.width * baseScale * zoom,
                              height: image.size.height * baseScale * zoom)
        let factor = output.width / max(side, 1)
        let origin = CGPoint(
            x: (output.width - drawSize.width) / 2 + offset.width * factor,
            y: (output.height - drawSize.height) / 2 + offset.height * factor
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: output, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
    }
}

/// 相册选择 + 裁剪；点一下头像即可换。
struct AvatarPickerButton<Label: View>: View {
    var loadingChanged: (Bool) -> Void = { _ in }
    let onPicked: (UIImage) -> Void
    @ViewBuilder let label: () -> Label

    @Environment(AuthStore.self) private var auth
    @State private var selection: PhotosPickerItem?
    @State private var cropImage: CropImage?
    @State private var isLoading = false
    @State private var failed = false
    @State private var request: UUID?
    private var viewer: TeamViewer { TeamViewer(auth) }

    var body: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            label()
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "camera.fill")
                        .uniFont(10, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(.black.opacity(0.7), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                        .offset(x: 2, y: 2)
                }
                .overlay {
                    if isLoading {
                        UniBusy().tint(UniColor.ink)
                            .padding(6).background(UniColor.surface, in: Circle())
                            .accessibilityLabel("正在读取头像")
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .onChange(of: viewer) { _,_ in
            request = nil
            selection = nil
            cropImage = nil
            isLoading = false
            loadingChanged(false)
            failed = false
        }
        .task(id: selection) {
            guard let selection else { return }
            let owner = viewer, token = UUID()
            request = token
            isLoading = true
            loadingChanged(true)
            defer {
                if request == token {
                    request = nil
                    isLoading = false
                    loadingChanged(false)
                }
            }
            do {
                guard let data = try await selection.loadTransferable(type: Data.self), data.count <= 36 * 1024 * 1024 else {
                    throw URLError(.cannotDecodeContentData)
                }
                try Task.checkCancellation()
                let image = try await Task.detached(priority: .userInitiated) {
                    try ToolImaging.decode(data, limit: 2048)
                }.value
                guard !Task.isCancelled, request == token, owner == viewer, selection == self.selection else { return }
                cropImage = CropImage(image: image)
            } catch {
                if !Task.isCancelled, request == token, owner == viewer, self.selection == selection {
                    failed = true
                    self.selection = nil
                }
            }
        }
        .uniAlert("无法打开这张照片", isPresented: $failed) {
            Button("好", role: .cancel) {}
        } message: { Text("请换一张不超过 36 MB 的静态照片。") }
        .fullScreenCover(item: $cropImage, onDismiss: { selection = nil }) { crop in
            AvatarCropView(
                image: crop.image,
                onCancel: { cropImage = nil; selection = nil },
                onCrop: { image in
                    guard cropImage?.id == crop.id else { return }
                    cropImage = nil
                    selection = nil
                    onPicked(image)
                }
            )
        }
    }
}
