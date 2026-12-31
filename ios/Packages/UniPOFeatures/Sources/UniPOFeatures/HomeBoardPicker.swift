import SwiftUI
import UniPOCore
import UniPOUI

/// At normal text sizes the five destinations use the whole width. At larger
/// sizes the labels stay readable and the selected one slides into view.
@MainActor
struct HomeBoardPicker: View {
    let board: String
    let choose: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var selection
    static let options = [
        (FeedStore.followingBoard, "关注"),
        ("recommend", "推荐"),
        ("school", "校园墙"),
        ("college", "学院"),
        ("major", "专业")
    ]

    var body: some View {
        ViewThatFits(in:.horizontal) {
            items(expand:true)
            ScrollViewReader { proxy in
                ScrollView(.horizontal,showsIndicators:false) {
                    items(expand:false)
                }
                .onChange(of:board,initial:true) { _, key in
                    withAnimation(reduced ? nil : UniMotion.change) { proxy.scrollTo(key,anchor:.center) }
                }
            }
        }
        .overlay(alignment:.bottom) { Divider().opacity(0.4) }
        .background(UniColor.surface)
    }

    private func items(expand: Bool) -> some View {
        HStack(spacing:expand ? 0 : 10) {
            ForEach(Self.options,id:\.0) { item in
                let selected = item.0 == board
                Button { choose(item.0) } label: {
                    ZStack {
                        // Keep neighbouring titles still while the active title grows.
                        Text(item.1).uniFont(18,weight:.bold).fixedSize().hidden().accessibilityHidden(true)
                        Text(item.1).uniFont(selected ? 18 : 16, weight:selected ? .bold : .medium)
                            .foregroundStyle(selected ? UniColor.ink : UniColor.secondary)
                            .fixedSize()
                    }
                    .padding(.bottom,4)
                    .padding(.horizontal,4)
                    .frame(minWidth:46,maxWidth:expand ? CGFloat.infinity : nil,minHeight:45)
                    .overlay(alignment:.bottom) {
                        if selected {
                            BoardInk().fill(UniColor.blue)
                                .frame(width:26,height:5).padding(.bottom,3)
                                .matchedGeometryEffect(id:"board",in:selection)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale:0.975))
                .accessibilityLabel(item.1)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .id(item.0)
            }
        }
        .padding(.horizontal,9)
        .animation(reduced ? nil : UniMotion.transition,value:board)
    }
}

/// All channel indicators share the same optical weight, including the wider
/// text-size layouts. Its center moves independently of each title's width.
struct BoardInk: Shape {
    func path(in rect: CGRect) -> Path {
        let height = min(2.6, rect.height)
        let ink = CGRect(x:rect.minX + rect.width * 0.10, y:rect.midY - height / 2,
                         width:rect.width * 0.8, height:height)
        return Path(roundedRect:ink,cornerRadius:height / 2)
    }
}

struct CampusSearchGlyph: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width,size.height) / 24
            context.scaleBy(x:s,y:s)
            var glyph = Path(ellipseIn:CGRect(x:2.5,y:2.5,width:15.4,height:15.4))
            glyph.move(to:CGPoint(x:15.9,y:15.9))
            glyph.addLine(to:CGPoint(x:21.5,y:21.5))
            context.stroke(glyph, with:.color(UniColor.ink),
                           style:StrokeStyle(lineWidth:2.05,lineCap:.round))
        }
        .accessibilityHidden(true)
    }
}
