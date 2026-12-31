import SwiftUI
import UniPOUI

/// 通用校园示意图。以首页的 140 × 76 为画板，容器比例变化时等比居中。
private struct CampusSketch: View {
    let draw: (inout GraphicsContext) -> Void

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 140, size.height / 76)
            guard scale > 0 else { return }
            context.translateBy(x: (size.width - 140 * scale) / 2, y: (size.height - 76 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            draw(&context)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private extension GraphicsContext {
    func campusStroke(_ path: Path, color: Color = UniColor.blue, width: CGFloat = 1.75) {
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    func campusLine(_ points: [(CGFloat, CGFloat)], color: Color = UniColor.blue, width: CGFloat = 1.75) {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        campusStroke(path, color: color, width: width)
    }

    func campusDot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) {
        let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
        fill(Path(ellipseIn: rect), with: .color(color))
    }
}

struct LibraryIllustration: View {
    var body: some View {
        CampusSketch { ctx in
            let ink = UniColor.ink
            ctx.campusDot(44, 39, 33, UniColor.blue.opacity(0.09))
            ctx.campusDot(115, 17, 9, UniColor.link.opacity(0.32))
            ctx.campusLine([(6, 68), (134, 68)], color: ink)
            ctx.campusLine([(9, 14), (99, 14)], color: ink, width: 2)
            ctx.campusLine([(12, 68), (12, 18), (96, 18), (96, 68)])

            // 拱形窗框和细窗棂。
            for x in [18, 45, 72] as [CGFloat] {
                var arch = Path()
                arch.move(to: CGPoint(x: x, y: 60))
                arch.addLine(to: CGPoint(x: x, y: 33))
                arch.addQuadCurve(to: CGPoint(x: x + 9, y: 24), control: CGPoint(x: x, y: 24))
                arch.addQuadCurve(to: CGPoint(x: x + 18, y: 33), control: CGPoint(x: x + 18, y: 24))
                arch.addLine(to: CGPoint(x: x + 18, y: 60))
                arch.closeSubpath()
                ctx.fill(arch, with: .color(UniColor.blue.opacity(0.09)))
                ctx.campusStroke(arch, width: 2)
                ctx.campusLine([(x + 9, 25), (x + 9, 59)], width: 1.5)
                for y in [36, 48] as [CGFloat] {
                    ctx.campusLine([(x, y), (x + 18, y)], width: 1.5)
                }
            }

            // 展开的书遮住右侧窗台，书脊落在基线上。
            var book = Path()
            book.move(to: CGPoint(x: 105, y: 45))
            book.addQuadCurve(to: CGPoint(x: 78, y: 39), control: CGPoint(x: 93, y: 37))
            book.addLine(to: CGPoint(x: 78, y: 61))
            book.addQuadCurve(to: CGPoint(x: 105, y: 68), control: CGPoint(x: 93, y: 60))
            book.addQuadCurve(to: CGPoint(x: 132, y: 61), control: CGPoint(x: 117, y: 60))
            book.addLine(to: CGPoint(x: 132, y: 39))
            book.addQuadCurve(to: CGPoint(x: 105, y: 45), control: CGPoint(x: 117, y: 37))
            book.closeSubpath()
            ctx.fill(book, with: .color(.white))
            ctx.campusStroke(book, color: ink, width: 2)
            ctx.campusLine([(105, 45), (105, 68)], color: ink)
            for y in [47, 53] as [CGFloat] {
                ctx.campusLine([(84, y), (91, y + 0.5), (98, y + 3)], width: 1.5)
                ctx.campusLine([(112, y + 3), (119, y + 0.5), (126, y)], width: 1.5)
            }
        }
    }
}

struct FieldIllustration: View {
    var body: some View {
        CampusSketch { ctx in
            let ink = UniColor.ink
            ctx.campusDot(49, 39, 33, UniColor.blue.opacity(0.09))
            ctx.campusDot(99, 15, 9, UniColor.link.opacity(0.32))

            // 雨棚下两组阶梯看台，中间留出通道。
            ctx.campusLine([(10, 26), (28, 13), (74, 13), (92, 26), (10, 26)], color: ink, width: 2)
            for x in [27, 43, 59] as [CGFloat] {
                ctx.campusLine([(x, 26), (x + 8, 14), (x + 16, 26)], width: 1.5)
            }
            for x in [18, 84] as [CGFloat] {
                ctx.campusLine([(x, 26), (x, 50)], color: ink)
            }
            for n in 0..<3 {
                let step = CGFloat(n) * 3
                let y = 33 + 2 * step
                ctx.campusLine([(29 - step, y), (47 - step, y)], width: 2)
                ctx.campusLine([(55 + step, y), (73 + step, y)], width: 2)
            }

            // 灯塔、栏杆和跑道由同一条场地边线衔接。
            ctx.campusLine([(120, 28), (120, 50)], color: ink, width: 2)
            ctx.campusLine([(114, 50), (120, 37), (126, 50)], color: ink)
            let lights = Path(roundedRect: CGRect(x: 110, y: 14, width: 20, height: 14), cornerRadius: 3)
            ctx.fill(lights, with: .color(ink))
            for x in [114, 120, 126] as [CGFloat] {
                ctx.campusDot(x, 18, 1.5, .white)
                ctx.campusDot(x, 24, 1.5, .white)
            }
            ctx.campusLine([(6, 50), (134, 50)], color: ink)
            for n in 0..<3 {
                let lane = CGFloat(n) * 16
                var track = Path()
                track.move(to: CGPoint(x: 8 + lane, y: 69))
                track.addQuadCurve(to: CGPoint(x: 68 + lane, y: 55 + lane / 3),
                                   control: CGPoint(x: 26 + lane, y: 55 + lane / 3))
                track.addLine(to: CGPoint(x: 134, y: 55 + lane / 3))
                ctx.campusStroke(track)
            }
        }
    }
}

/// 只在成功加载且没有结果时使用。小屏上下排，辅助字号下只保留说明。
struct CampusEmptyState<Scene: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    let title: String
    @ViewBuilder let scene: () -> Scene

    var body: some View {
        Group {
            if size.isAccessibilitySize {
                message
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: UniSpace.md) {
                        message.frame(minWidth: 144, maxWidth: .infinity, alignment: .leading)
                        scene().frame(width: 140, height: 76)
                    }
                    VStack(spacing: UniSpace.md) {
                        scene().frame(maxWidth: 140).frame(height: 76)
                        message.multilineTextAlignment(.center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, UniSpace.xl)
    }

    private var message: some View {
        Text(title)
            .font(.body.weight(.semibold))
            .foregroundStyle(UniColor.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}
