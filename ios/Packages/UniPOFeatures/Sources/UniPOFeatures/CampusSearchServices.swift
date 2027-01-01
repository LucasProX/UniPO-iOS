import SwiftUI
import UniPOCore
import UniPOUI

/// A shared 24-point drawing grid keeps the silhouettes legible in a list,
/// a four-column personal shortcut and the larger document tools.
enum ServiceMark: Hashable {
    case market, circles, ticket, notice, growth, tools, mail, people, help
    case bookmark, history, posts, pencil, wallet, book, route, school, shield, switchUser
    case photograph, pages, signature, scanner, text, resize, portrait, stitch
    case timetable, date, grades, target, countdown, map, resume, jobs, bills, rota, draw
    case create, poll, search, finder, cat, dish, compare
    case preferences, bell, blocked, report, clean, about, lock, signOut, remove
}

struct ServiceGlyph: View {
    let mark: ServiceMark
    let size: CGFloat
    var ink: Color
    var accent: Color
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ mark: ServiceMark, size: CGFloat = 24, ink: Color = UniColor.inkSoft, accent: Color = UniColor.link) {
        self.mark = mark
        self.size = size
        self.ink = ink
        self.accent = accent
    }

    var body: some View {
        let weight: CGFloat = contrast == .increased ? 2.15 : size < 21 ? 1.82 : 1.62
        return Canvas { context, bounds in
            context.scaleBy(x: bounds.width / 24, y: bounds.height / 24)
            ServicePen(canvas: context, ink: ink, accent: accent, weight: weight).paint(mark)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ServicePen {
    let canvas: GraphicsContext
    let ink: Color
    let accent: Color
    let weight: CGFloat

    private func stroke(_ path: Path, blue: Bool = false) {
        canvas.stroke(path, with: .color(blue ? accent : ink),
                      style: StrokeStyle(lineWidth: weight, lineCap: .round, lineJoin: .round))
    }

    private func line(_ points: [(CGFloat, CGFloat)], blue: Bool = false) {
        guard let first = points.first else { return }
        var p = Path()
        p.move(to: CGPoint(x: first.0, y: first.1))
        for point in points.dropFirst() { p.addLine(to: CGPoint(x: point.0, y: point.1)) }
        stroke(p, blue: blue)
    }

    private func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ r: CGFloat = 2.5, blue: Bool = false) {
        stroke(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: r), blue: blue)
    }

    private func ring(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, blue: Bool = false) {
        stroke(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), blue: blue)
    }

    private func dot(_ x: CGFloat, _ y: CGFloat, blue: Bool = true) {
        let r = weight * 0.72
        canvas.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                    with: .color(blue ? accent : ink))
    }

    private func curve(_ x: CGFloat, _ y: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ endX: CGFloat, _ endY: CGFloat, blue: Bool = false) {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y))
        path.addQuadCurve(to: CGPoint(x: endX, y: endY), control: CGPoint(x: cx, y: cy))
        stroke(path, blue: blue)
    }

    func paint(_ mark: ServiceMark) {
        switch mark {
        case .cat:
            var cat = Path()
            cat.move(to: .init(x: 3, y: 12))
            cat.addLine(to: .init(x: 3.7, y: 3.7))
            cat.addLine(to: .init(x: 8.6, y: 6.3))
            cat.addQuadCurve(to: .init(x: 15.4, y: 6.3), control: .init(x: 12, y: 5.2))
            cat.addLine(to: .init(x: 20.3, y: 3.7))
            cat.addLine(to: .init(x: 21, y: 12))
            cat.addCurve(to: .init(x: 3, y: 12), control1: .init(x: 23, y: 23.5), control2: .init(x: 1, y: 23.5))
            stroke(cat)
            dot(8, 12.5, blue: false)
            dot(16, 12.5, blue: false)
            line([(11, 15.7), (12, 16.5), (13, 15.7)], blue: true)
        case .dish:
            line([(2.5, 11), (21.5, 11)])
            curve(2.5, 11, 4, 19, 12, 19)
            curve(21.5, 11, 20, 19, 12, 19)
            line([(8, 20.8), (16, 20.8)])
            curve(8, 8, 5.5, 5, 8.5, 2.5, blue: true)
            curve(13, 8, 10.5, 5, 13.5, 2.5, blue: true)
            curve(18, 8, 15.5, 5, 18.5, 2.5, blue: true)
        case .market:
            var bag = Path()
            bag.move(to: .init(x: 4.5, y: 7))
            bag.addLine(to: .init(x: 19.5, y: 7))
            bag.addLine(to: .init(x: 20.6, y: 17.7))
            bag.addQuadCurve(to: .init(x: 17.7, y: 21), control: .init(x: 21, y: 21))
            bag.addLine(to: .init(x: 6.3, y: 21))
            bag.addQuadCurve(to: .init(x: 3.4, y: 17.7), control: .init(x: 3, y: 21))
            bag.closeSubpath()
            stroke(bag)
            curve(8.4, 9.7, 8.4, 2.7, 12, 2.7, blue: true)
            curve(12, 2.7, 15.6, 2.7, 15.6, 9.7, blue: true)
        case .circles:
            ring(9.5, 10.3, 7.4)
            var arc = Path()
            arc.addArc(center: CGPoint(x: 15.1, y: 14.3), radius: 6.6,
                       startAngle: .degrees(-68), endAngle: .degrees(129), clockwise: false)
            stroke(arc, blue: true)
            dot(9.5, 10.3)
        case .ticket:
            var t = Path()
            t.move(to: .init(x: 2, y: 9.3))
            t.addLine(to: .init(x: 2, y: 6))
            t.addQuadCurve(to: .init(x: 4, y: 4), control: .init(x: 2, y: 4))
            t.addLine(to: .init(x: 20, y: 4))
            t.addQuadCurve(to: .init(x: 22, y: 6), control: .init(x: 22, y: 4))
            t.addLine(to: .init(x: 22, y: 9.3))
            t.addCurve(to: .init(x: 22, y: 14.7), control1: .init(x: 18.2, y: 9.8), control2: .init(x: 18.2, y: 14.2))
            t.addLine(to: .init(x: 22, y: 18))
            t.addQuadCurve(to: .init(x: 20, y: 20), control: .init(x: 22, y: 20))
            t.addLine(to: .init(x: 4, y: 20))
            t.addQuadCurve(to: .init(x: 2, y: 18), control: .init(x: 2, y: 20))
            t.addLine(to: .init(x: 2, y: 14.7))
            t.addCurve(to: .init(x: 2, y: 9.3), control1: .init(x: 5.8, y: 14.2), control2: .init(x: 5.8, y: 9.8))
            stroke(t)
            for y in [7, 11, 15] { line([(15, CGFloat(y)), (15, CGFloat(y + 2))], blue: true) }
        case .notice:
            line([(3, 9), (10, 9), (18, 4), (18, 19), (10, 15), (3, 15), (3, 9)])
            line([(6, 15), (7.6, 21), (11, 21), (9.4, 15)])
            curve(21, 9.4, 23, 11.6, 21, 14, blue: true)
        case .growth:
            line([(2, 8.5), (12, 3), (22, 8.5), (12, 14), (2, 8.5)])
            line([(5.5, 11), (5.5, 17.5)])
            curve(5.5, 17.5, 12, 22.8, 18.5, 17.5)
            line([(18.5, 17.5), (18.5, 11)])
            line([(22, 8.5), (22, 15.4)], blue: true)
        case .tools:
            box(2.5, 7, 19, 13.5, 3)
            line([(8, 7), (8, 4), (16, 4), (16, 7)])
            line([(3, 12.5), (9.5, 12.5)])
            line([(14.5, 12.5), (21, 12.5)])
            box(10, 11, 4, 4, 1.2, blue: true)
        case .mail:
            box(2, 5, 20, 14.5, 3)
            line([(3, 6.5), (12, 13), (21, 6.5)], blue: true)
        case .people, .switchUser:
            ring(9, 7.5, 4)
            curve(2.5, 20, 3.2, 14, 9, 14)
            curve(9, 14, 12.8, 14, 14.1, 16.6)
            if mark == .people {
                curve(16, 4.4, 21.5, 8, 16, 11.5, blue: true)
                curve(17.2, 14.6, 21, 15.4, 21.5, 20, blue: true)
            } else {
                line([(16, 8), (22, 8), (19.5, 5.5)], blue: true)
                line([(22, 13), (16, 13), (18.5, 15.5)], blue: true)
            }
        case .help:
            var path = Path(roundedRect: CGRect(x: 2.5, y: 3.5, width: 19, height: 15.5), cornerRadius: 6)
            path.move(to: CGPoint(x: 9.2, y: 19))
            path.addLine(to: CGPoint(x: 6, y: 21.5))
            stroke(path)
            line([(9, 11.3), (15, 11.3)], blue: true)
            line([(12, 8.3), (12, 14.3)], blue: true)
        case .bookmark:
            var ribbon = Path()
            ribbon.move(to: .init(x: 5, y: 21))
            ribbon.addLine(to: .init(x: 5, y: 5.5))
            ribbon.addQuadCurve(to: .init(x: 8, y: 2.5), control: .init(x: 5, y: 2.5))
            ribbon.addLine(to: .init(x: 16, y: 2.5))
            ribbon.addQuadCurve(to: .init(x: 19, y: 5.5), control: .init(x: 19, y: 2.5))
            ribbon.addLine(to: .init(x: 19, y: 21))
            ribbon.addLine(to: .init(x: 12, y: 16.5))
            ribbon.closeSubpath()
            stroke(ribbon)
            line([(9.8, 7.5), (14.2, 7.5)], blue: true)
        case .history:
            var arc = Path()
            arc.addArc(center: .init(x: 12.3, y: 12), radius: 9,
                       startAngle: .degrees(157), endAngle: .degrees(203), clockwise: true)
            stroke(arc)
            line([(2.5, 4.7), (3.1, 9.1), (7.7, 8.6)])
            line([(12.4, 7), (12.4, 12), (16.1, 14.3)], blue: true)
        case .posts, .text:
            box(4, 2.5, 16, 19, 3)
            line([(8, 7.4), (16, 7.4)])
            line([(8, 12), (16, 12)])
            line([(8, 16.6), (12.4, 16.6)], blue: true)
        case .pencil:
            line([(4, 15), (16.5, 2.5), (21.5, 7.5), (9, 20), (2.8, 21.2), (4, 15)])
            line([(13.6, 5.4), (18.6, 10.4)])
            line([(14.4, 20.6), (21, 20.6)], blue: true)
        case .wallet:
            box(2.5, 6, 19, 14.5, 3)
            line([(4, 6), (16.7, 2.5), (17.7, 6)])
            dot(16, 13.2)
        case .book:
            curve(2.5, 4.5, 7.5, 3.6, 12, 6)
            curve(12, 6, 16.5, 3.6, 21.5, 4.5)
            curve(2.5, 18, 7.5, 17.1, 12, 19.5)
            curve(12, 19.5, 16.5, 17.1, 21.5, 18)
            line([(2.5, 4.5), (2.5, 18)])
            line([(21.5, 4.5), (21.5, 18)])
            line([(12, 6), (12, 19.5)], blue: true)
        case .route:
            ring(5, 18, 2.5)
            ring(19, 5.5, 2.5, blue: true)
            var path = Path()
            path.move(to: .init(x: 7.5, y: 18))
            path.addLine(to: .init(x: 16.5, y: 18))
            path.addCurve(to: .init(x: 16.5, y: 11.5), control1: .init(x: 21, y: 18), control2: .init(x: 21, y: 11.5))
            path.addLine(to: .init(x: 7.5, y: 11.5))
            path.addCurve(to: .init(x: 7.5, y: 5.5), control1: .init(x: 3, y: 11.5), control2: .init(x: 3, y: 5.5))
            path.addLine(to: .init(x: 13, y: 5.5))
            stroke(path)
        case .school:
            line([(2.5, 8), (12, 2.7), (21.5, 8), (2.5, 8)])
            for x in [5, 9.7, 14.3, 19] as [CGFloat] { line([(x, 10.8), (x, 17.8)]) }
            line([(2.5, 20.7), (21.5, 20.7)], blue: true)
        case .shield:
            var path = Path()
            path.move(to: .init(x: 12, y: 2.5))
            path.addLine(to: .init(x: 20, y: 5.3))
            path.addCurve(to: .init(x: 12, y: 21.5), control1: .init(x: 20, y: 14), control2: .init(x: 18.6, y: 18.2))
            path.addCurve(to: .init(x: 4, y: 5.3), control1: .init(x: 5.4, y: 18.2), control2: .init(x: 4, y: 14))
            path.closeSubpath()
            stroke(path)
            line([(8.5, 11.8), (11, 14.3), (15.8, 9.5)], blue: true)
        case .create:
            box(3, 3, 18, 18, 4)
            line([(7.5, 12), (16.5, 12)], blue: true)
            line([(12, 7.5), (12, 16.5)], blue: true)
        case .poll:
            box(2.5, 3, 19, 18, 4)
            line([(7.5, 16.7), (7.5, 12.8)])
            line([(12, 16.7), (12, 7.4)], blue: true)
            line([(16.5, 16.7), (16.5, 10)])
        case .search:
            ring(10.5, 10.5, 7.9)
            line([(16.3, 16.3), (21.4, 21.4)])
        case .compare:
            box(3, 6, 7, 15, 2)
            box(14, 3, 7, 15, 2, blue: true)
            line([(5.8, 10.2), (7.2, 10.2)])
            line([(16.8, 7.2), (18.2, 7.2)], blue: true)
        case .preferences, .bell, .blocked, .report, .clean, .about, .lock, .signOut, .remove:
            paintSetting(mark)
        default: paintTool(mark)
        }
    }

    private func paintSetting(_ mark: ServiceMark) {
        switch mark {
        case .preferences:
            line([(3, 7.5), (6, 7.5)])
            ring(8.5, 7.5, 2.5, blue: true)
            line([(11, 7.5), (21, 7.5)])
            line([(3, 16.5), (13, 16.5)])
            ring(15.5, 16.5, 2.5)
            line([(18, 16.5), (21, 16.5)])
        case .bell:
            var bell = Path()
            bell.move(to: .init(x: 3.4, y: 17))
            bell.addCurve(to: .init(x: 12, y: 3.2), control1: .init(x: 8, y: 13), control2: .init(x: 2, y: 3.2))
            bell.addCurve(to: .init(x: 20.6, y: 17), control1: .init(x: 22, y: 3.2), control2: .init(x: 16, y: 13))
            bell.closeSubpath()
            stroke(bell)
            curve(9.7, 20.1, 12, 22.7, 14.3, 20.1, blue: true)
        case .blocked:
            ring(12, 12, 9)
            line([(7.7, 12), (16.3, 12)], blue: true)
        case .report:
            line([(5, 21), (5, 3.8)])
            curve(5, 3.8, 8, 2, 12, 4)
            curve(12, 4, 16, 6, 20, 4)
            line([(20, 4), (20, 14)])
            curve(20, 14, 16, 16, 12, 14, blue: true)
            curve(12, 14, 8, 12, 5, 13.8, blue: true)
        case .clean:
            line([(8, 19), (3, 14), (14.5, 2.5), (21.5, 9.5), (12, 19), (8, 19)])
            line([(8.5, 8.5), (15.5, 15.5)], blue: true)
            line([(10, 21.5), (21, 21.5)])
        case .about:
            ring(12, 12, 9)
            dot(12, 7.5)
            line([(11, 11), (12, 11), (12, 16.5)], blue: true)
        case .lock:
            box(4, 10, 16, 11, 3)
            curve(7, 10, 7, 2.8, 12, 2.8)
            curve(12, 2.8, 17, 2.8, 17, 10)
            line([(12, 14.3), (12, 16.7)], blue: true)
        case .signOut:
            line([(13.5, 5), (13.5, 3.5), (4, 3.5), (4, 20.5), (13.5, 20.5), (13.5, 19)])
            line([(9, 12), (21, 12)], blue: true)
            line([(17, 8), (21, 12), (17, 16)], blue: true)
        case .remove:
            line([(3, 6), (21, 6)])
            line([(9, 5), (9, 3), (15, 3), (15, 5)])
            line([(5.5, 6), (6.4, 21), (17.6, 21), (18.5, 6)])
            line([(10, 10), (10, 17)])
            line([(14, 10), (14, 17)])
        default: break
        }
    }

    private func paintTool(_ mark: ServiceMark) {
        switch mark {
        case .photograph:
            box(3, 3, 18, 18, 3)
            dot(8, 8)
            line([(3, 17), (8.3, 12.2), (11.6, 15.3), (16.8, 10), (21, 14.2)])
        case .pages:
            box(7, 3, 14, 15, 2.8)
            line([(3, 7), (3, 19.5), (4.5, 21), (16, 21)])
            line([(11, 8), (17, 8)], blue: true)
            line([(11, 12), (14, 12)], blue: true)
        case .signature:
            var path = Path()
            path.move(to: .init(x: 2, y: 16.5))
            path.addCurve(to: .init(x: 10, y: 4), control1: .init(x: 7, y: 14), control2: .init(x: 15, y: 5))
            path.addCurve(to: .init(x: 6, y: 17.5), control1: .init(x: 7.5, y: 3.5), control2: .init(x: 5, y: 14))
            path.addCurve(to: .init(x: 13, y: 11.3), control1: .init(x: 7, y: 20), control2: .init(x: 11.5, y: 10))
            path.addQuadCurve(to: .init(x: 13, y: 16), control: .init(x: 14.2, y: 11.4))
            path.addQuadCurve(to: .init(x: 21, y: 12), control: .init(x: 18.8, y: 11))
            stroke(path)
            line([(11, 20.2), (21, 20.2)], blue: true)
        case .scanner, .finder:
            line([(3, 8), (3, 5), (5, 3), (8, 3)])
            line([(16, 3), (19, 3), (21, 5), (21, 8)])
            line([(21, 16), (21, 19), (19, 21), (16, 21)])
            line([(8, 21), (5, 21), (3, 19), (3, 16)])
            if mark == .scanner {
                line([(8, 8), (16, 8)])
                line([(8, 16), (13, 16)])
                line([(3, 12), (21, 12)], blue: true)
            } else { line([(7, 12), (17, 12)]) }
        case .resize:
            box(2.8, 3, 18.4, 18, 3)
            line([(6.7, 6.7), (11, 11), (6.8, 11)], blue: true)
            line([(11, 11), (11, 6.8)], blue: true)
            line([(17.3, 17.3), (13, 13), (17.2, 13)])
            line([(13, 13), (13, 17.2)])
        case .portrait:
            box(4, 2.5, 16, 19, 3)
            ring(12, 9, 3.2)
            curve(7.4, 17.8, 12, 12, 16.6, 17.8, blue: true)
        case .stitch:
            box(5, 2, 14, 20, 2.5)
            line([(5, 12), (19, 12)], blue: true)
            line([(9, 7), (15, 7)])
            line([(9, 17), (15, 17)])
        case .timetable, .date:
            box(3, 5, 18, 16, 3)
            line([(3, 10), (21, 10)])
            if mark == .date {
                line([(7.5, 2.6), (7.5, 6.8)])
                line([(16.5, 2.6), (16.5, 6.8)])
                dot(8, 15)
            } else {
                line([(9, 5), (9, 21)])
                line([(15, 5), (15, 21)])
                line([(3, 15.5), (21, 15.5)], blue: true)
            }
        case .grades:
            box(4, 2.5, 16, 19, 3.2)
            line([(7.5, 7), (16.5, 7)], blue: true)
            for x in [8, 12, 16] as [CGFloat] {
                dot(x, 12, blue: false)
                dot(x, 16.5, blue: false)
            }
        case .target:
            ring(11.2, 12.8, 8.7)
            ring(11.2, 12.8, 4.2)
            line([(11.2, 12.8), (21.2, 2.8)], blue: true)
            line([(17, 3), (17, 7), (21, 7)], blue: true)
        case .countdown:
            ring(12, 13.5, 8.1)
            line([(9.5, 2), (14.5, 2)])
            line([(12, 2), (12, 5.4)])
            line([(18.5, 7.2), (20.7, 5)])
            line([(12, 13.5), (15, 10)], blue: true)
        case .map:
            line([(2.5, 6), (9, 3), (15, 6), (21.5, 3), (21.5, 18), (15, 21),
                  (9, 18), (2.5, 21), (2.5, 6)])
            line([(9, 3), (9, 18)])
            line([(15, 6), (15, 21)], blue: true)
        case .resume:
            box(2, 4, 20, 16, 3)
            ring(8.5, 10, 2.2)
            curve(5.5, 15.7, 8.5, 12.5, 11.5, 15.7)
            line([(15, 9.5), (18.5, 9.5)], blue: true)
            line([(15, 14), (17.6, 14)], blue: true)
        case .jobs:
            box(2.5, 6.5, 19, 14, 3)
            line([(8.5, 6.5), (8.5, 3), (15.5, 3), (15.5, 6.5)])
            line([(8, 13.5), (11, 16.5), (16, 11.5)], blue: true)
        case .bills:
            ring(12, 12, 9.4)
            line([(8, 10), (16, 10)])
            line([(8, 14), (16, 14)], blue: true)
        case .rota:
            var first = Path(), second = Path()
            first.addArc(center: .init(x: 12, y: 12), radius: 8.8,
                         startAngle: .degrees(188), endAngle: .degrees(343), clockwise: false)
            second.addArc(center: .init(x: 12, y: 12), radius: 8.8,
                          startAngle: .degrees(8), endAngle: .degrees(163), clockwise: false)
            stroke(first)
            stroke(second, blue: true)
            line([(16.5, 9.2), (20.5, 9.5), (21, 5.5)])
            line([(7.5, 14.8), (3.5, 14.5), (3, 18.5)], blue: true)
        case .draw:
            box(3, 3, 18, 18, 4)
            dot(7.5, 7.5, blue: false)
            dot(16.5, 7.5, blue: false)
            dot(12, 12)
            dot(7.5, 16.5, blue: false)
            dot(16.5, 16.5, blue: false)
        default: break
        }
    }
}

struct CampusSearchService: Identifiable {
    let name, keywords: String
    let mark: ServiceMark
    let route: CampusDestination
    let quick: Bool
    var id: String { name }

    private init(_ name: String, _ keywords: String, _ mark: ServiceMark, _ route: CampusDestination,
                 quick: Bool = false) {
        self.name = name
        self.keywords = keywords
        self.mark = mark
        self.route = route
        self.quick = quick
    }

    static let entries: [CampusSearchService] = [
        .init("跳蚤市场", "闲置 二手 求购 出售 买卖 教材", .market, .market, quick: true),
        .init("兴趣圈", "圈子 社团 频道 文件 共享 资源 讨论", .circles, .circles, quick: true),
        .init("校内通知", "本校 消息 教务处 公告 报名 变更", .notice, .notices, quick: true),
        .init("工具箱", "免费 文件 格式转换", .tools, .tools, quick: true),
        .init("成长地图", "规划 学期 任务 专业 大一 大二 大三 大四", .growth, .growth),
        .init("表白墙", "校园来信 写信 投稿", .mail, .letters),
        .init("校园墙", "日常 校园互助 求助 失物招领 找搭子", .posts, .wall),
        .init("校园活动", "社团 签到 讲座 比赛 报名 候补", .ticket, .activities),
        .init("校园投票", "评选 挑战 征集", .poll, .poll),
        .init("校园猫", "猫咪 图鉴 领养 救助", .cat, .cat),
        .init("食堂指南", "吃饭 菜品 美食 外卖 夜宵", .dish, .dish),
        .init("扫码", "扫一扫 海报 分享 签到 校园链接", .finder, .scanner),
        .init("闲置咨询", "私信 二手 商品 咨询", .jobs, .marketInquiries),
        .init("我的闲置", "二手 上架 下架 已售", .market, .exchange),
        .init("组织申请", "认证 社团 入驻", .resume, .applications)
    ]
}

struct CampusSearchMatches {
    let tools: [ToolKind]
    let services: [CampusSearchService]
    var empty: Bool { tools.isEmpty && services.isEmpty }

    init(_ text: String) {
        tools = ToolKind.allCases.filter {
            CampusSearchRules.matches(text, name: $0.info.name, keywords: $0.info.keywords)
        }
        services = CampusSearchService.entries.filter {
            CampusSearchRules.matches(text, name: $0.name, keywords: $0.keywords)
        }
    }
}

private struct CampusServiceRows: View {
    let entries: [CampusSearchService]
    let open: (CampusDestination) -> Void

    var body: some View {
        ForEach(entries) { item in
            Button { open(item.route) } label: {
                HStack(spacing: 13) {
                    ServiceGlyph(item.mark, size: 22)
                    Text(item.name).font(.body.weight(.medium)).foregroundStyle(UniColor.ink)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.forward").font(.caption2).foregroundStyle(UniColor.tertiary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
        }
    }
}

struct CampusSearchLanding: View {
    let servicesOnly: Bool
    let submit: (String) -> Void
    let open: (CampusDestination) -> Void
    @ScaledMetric private var itemWidth: CGFloat = 66

    private var shortcuts: [CampusSearchService] {
        CampusSearchService.entries.filter(\.quick)
    }

    private func shortcut(_ item: CampusSearchService) -> some View {
        Button { open(item.route) } label: {
            VStack(spacing: 9) {
                ServiceGlyph(item.mark, size: 25)
                Text(item.name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: itemWidth, maxWidth: .infinity, minHeight: 66).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var body: some View {
        let hints = servicesOnly ? ["PDF", "电子签名", "证件照", "绩点"] : ["四级", "实习", "校园猫", "失物招领"]
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(hints, id: \.self) { hint in
                        Button { submit(hint) } label: {
                            Text(hint).font(.subheadline.weight(.medium)).foregroundStyle(UniColor.link)
                                .padding(.trailing, 12)
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.scrollIndicators(.hidden)
        } header: {
            Text("试试这些").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
        }
        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        GuideSearchExamples(use: submit)
        Section {
            // Four, two or one per row. Never leave a fourth entry stranded under a row of three.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) { ForEach(shortcuts) { shortcut($0) } }
                VStack(spacing: 14) {
                    HStack(alignment: .top, spacing: 10) { ForEach(Array(shortcuts.prefix(2))) { shortcut($0) } }
                    HStack(alignment: .top, spacing: 10) { ForEach(Array(shortcuts.dropFirst(2))) { shortcut($0) } }
                }
                VStack(spacing: 14) { ForEach(shortcuts) { shortcut($0) } }
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        } header: {
            HStack {
                Text("校园直达").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Spacer(minLength: 8)
                UniNavigationLink {
                    List { CampusServiceRows(entries: CampusSearchService.entries, open: open) }
                        .listStyle(.plain)
                        .navigationTitle("全部服务")
                } label: {
                    HStack(spacing: 4) {
                        Text("全部服务")
                        Image(systemName: "chevron.right").font(.caption)
                    }.frame(minHeight: 40)
                }
            }.textCase(nil)
        }
        Section {
            UniNavigationLink { StudyHome(page: .library) } label: {
                Label { Text("全部成长指南") } icon: { ServiceGlyph(.book, size: 21) }
            }
            UniNavigationLink { StudyHome(page: .tracks(nil)) } label: {
                Label { Text("专业成长路线") } icon: { ServiceGlyph(.route, size: 21) }
            }
        }
    }
}

struct CampusSearchMatchesSection: View {
    let matches: CampusSearchMatches
    let expanded: Bool
    let more: () -> Void
    let open: (CampusDestination) -> Void

    var body: some View {
        if !matches.services.isEmpty {
            Section("校园服务") {
                CampusServiceRows(entries: Array(matches.services.prefix(expanded ? matches.services.count : 3)), open: open)
                if !expanded && matches.services.count > 3 { Button("全部匹配服务", action: more) }
            }
        }
        if !matches.tools.isEmpty {
            Section("工具") {
                ForEach(matches.tools.prefix(expanded ? matches.tools.count : 3)) { tool in
                    Button { open(.link(.tool(tool.rawValue))) } label: {
                        HStack(spacing: 12) {
                            ToolArtwork(kind: tool, size: 27)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(tool.info.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                Text(tool.summary).font(.footnote).foregroundStyle(.secondary)
                            }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }.padding(.vertical, 3)
                    }.buttonStyle(.plain)
                }
                if !expanded && matches.tools.count > 3 { Button("全部匹配工具", action: more) }
            }
        }
    }
}

/// Only rendered from an explicit, still current submission. Navigation passes
/// the public keyword to the real browser so filters and pagination stay native.
struct CampusSearchRelated: View {
    let term: String
    let signedIn: Bool
    let signIn: () -> Void

    var body: some View {
        Section {
            if signedIn {
                UniNavigationLink { CampusGate { MarketBrowser(initial: MarketCriteria(text: term)) } } label: {
                    Label { Text("搜闲置") } icon: { ServiceGlyph(.market, size: 21) }
                }
                UniNavigationLink { CampusGate { ChannelDirectory(initialQuery: term) } } label: {
                    Label { Text("找兴趣圈") } icon: { ServiceGlyph(.circles, size: 21) }
                }
                UniNavigationLink { CampusGate { SchoolBulletinsView(term: term) } } label: {
                    Label { Text("查校内通知") } icon: { ServiceGlyph(.notice, size: 21) }
                }
            } else {
                Button("登录后搜索本校闲置、兴趣圈和通知", action: signIn)
            }
        } header: {
            Text("继续查「\(term)」").lineLimit(2).textCase(nil)
        }
    }
}
