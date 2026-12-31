import SwiftUI
import UniPOUI
import UIKit
import UniPOCore

enum BannerImaging {
    static func decode(_ data:Data) throws -> UIImage {
        guard !data.isEmpty, data.count <= 25*1024*1024 else { throw ToolIssue("请选一张小于 25 MB 的照片") }
        return try ToolImaging.decode(data,limit:2400)
    }

    static func encode(_ image:UIImage,frame:BannerFrame) throws -> Data {
        let output = try frame.outputSize()
        guard image.size == frame.image else { throw ToolIssue("请重新选择照片") }
        let result = ToolImaging.render(output,opaque:true) { _ in
            image.draw(in:frame.drawRect(width:output.width))
        }
        return try ToolImaging.encode(result,format:.jpeg,quality:0.87,kilobytes:5120)
    }
}

struct BannerFraming: View {
    let format: BannerFrame.Format
    let image: UIImage
    let cancel: () -> Void
    let accept: (Data) -> Void
    @State private var frame: BannerFrame?
    @State private var error: String?
    @State private var saving = false
    @GestureState private var translation = CGSize.zero
    @GestureState private var scale:CGFloat = 1

    var body:some View {
        NavigationStack {
            GeometryReader { layout in
                VStack(spacing:12) {
                    if let frame {
                        let width = max(1,min(720,layout.size.width-36,layout.size.height*0.55*format.aspect))
                        banner(frame,width:width)
                            .padding(.top,max(0,(layout.size.height-width/format.aspect-238)*0.48))
                        ScrollView {
                            VStack(spacing:14) {
                                Text(format == .circle ? "拖动或双指缩放。中间方框是列表展示的区域。" : "拖动或双指缩放。主页会在照片下方叠加个人信息。")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                HStack(spacing:14) {
                                    Image(systemName:"minus.magnifyingglass")
                                    UniRangeControl(value:Binding(get:{ frame.zoom },set:{ next in
                                        if let prior = self.frame { self.frame = prior.moved(scale:next/prior.zoom) }
                                    }),in:1...4)
                                    .accessibilityLabel("照片缩放")
                                    Image(systemName:"plus.magnifyingglass")
                                }.padding(.horizontal,12)
                                Button("重置位置") { reset() }.frame(minHeight:44)
                            }.frame(maxWidth:520).padding(.horizontal,18)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    if let error { Text(error).foregroundStyle(UniColor.danger).padding() }
                }
                .frame(maxWidth:.infinity)
            }
            .disabled(saving)
            .navigationTitle(format == .profile ? "调整主页背景" : "调整封面").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                UniTopItem(placement:.cancellationAction) { Button("取消",action:cancel).disabled(saving) }
                UniTopItem(placement:.confirmationAction) {
                    if saving { UniBusy() }
                    else { Button("使用") { Task { await render() } }.disabled(frame == nil) }
                }
            }
            .tint(.white)
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(saving)
        .onAppear { if frame == nil { reset() } }
    }

    private func banner(_ value:BannerFrame,width:CGFloat) -> some View {
        let height = width/format.aspect
        let movement = CGSize(width:translation.width/width,height:translation.height/height)
        let shown = value.moved(by:movement,scale:scale).drawRect(width:width)
        return Color.white
            .frame(width:width,height:height)
            .overlay(alignment:.topLeading) {
                Image(uiImage:image).resizable().frame(width:shown.width,height:shown.height)
                    .offset(x:shown.minX,y:shown.minY)
            }
            .overlay {
                if format == .circle {
                    Rectangle().strokeBorder(.white.opacity(0.88),style:StrokeStyle(lineWidth:1,dash:[5,4]))
                        .frame(width:height,height:height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:2)
                .updating($translation) { drag,state,_ in state = drag.translation }
                .onEnded { drag in
                    frame = frame?.moved(by:CGSize(width:drag.translation.width/width,height:drag.translation.height/height))
                })
            .simultaneousGesture(MagnificationGesture().updating($scale) { amount,state,_ in state = amount }
                .onEnded { amount in frame = frame?.moved(scale:amount) })
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(format == .profile ? "主页背景取景框" : "兴趣圈封面取景框")
            .accessibilityAction(named:"向左移动") { frame = value.moved(by:CGSize(width:-0.1,height:0)) }
            .accessibilityAction(named:"向右移动") { frame = value.moved(by:CGSize(width:0.1,height:0)) }
            .accessibilityAction(named:"向上移动") { frame = value.moved(by:CGSize(width:0,height:-0.1)) }
            .accessibilityAction(named:"向下移动") { frame = value.moved(by:CGSize(width:0,height:0.1)) }
    }

    private func reset() {
        do { frame = try BannerFrame(image:image.size,format:format); error = nil }
        catch { self.error = error.localizedDescription }
    }

    private func render() async {
        guard let frame,!saving else { return }
        saving = true
        defer { saving = false }
        do {
            let source = image
            let jpeg = try await Task.detached(priority:.userInitiated) { try BannerImaging.encode(source,frame:frame) }.value
            if !Task.isCancelled { accept(jpeg) }
        } catch { self.error = error.localizedDescription }
    }
}
