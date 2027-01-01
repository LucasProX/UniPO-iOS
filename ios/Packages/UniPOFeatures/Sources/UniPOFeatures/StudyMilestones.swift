import SwiftUI
import UniPOCore
import UniPOUI

/// Measure in the stack, not in the window. The eight stops change only when
/// content or type size changes. Moving the scroll view doesn't remeasure rows.
private struct StudyFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, last in last })
    }
}

private struct StudyStops: ScrollTargetBehavior {
    let frames: [String: CGRect]
    let enabled: Bool

    // On tall displays the first semester can sit above the viewport midpoint
    // even at offset zero. Keep it reachable without adding space above the intro.
    func readingLine(_ height: CGFloat) -> CGFloat {
        guard enabled, height > 260, let first = frames.values.map(\.midY).min() else { return height / 2 }
        return min(first, height / 2)
    }

    func anchor(for id: String?, height: CGFloat) -> UnitPoint {
        guard let id, let box = frames[id] else { return .center }
        guard height > box.height else { return .top }
        // ScrollViewReader aligns the same fraction of the row and viewport.
        let fraction = (readingLine(height) - box.height / 2) / (height - box.height)
        return UnitPoint(x: 0.5, y: max(0, min(1, fraction)))
    }

    func nearest(to y: CGFloat) -> String? {
        frames.min { left, right in
            let a = abs(y - left.value.midY)
            let b = abs(y - right.value.midY)
            return a == b ? left.value.midY < right.value.midY : a < b
        }?.key
    }

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let height = context.containerSize.height
        let proposed = target.rect.minY
        guard enabled, context.axes.contains(.vertical), height > 260, proposed > 0,
              context.contentSize.height > height else { return }
        let line = readingLine(height)
        let middle = proposed + line
        guard let id = nearest(to: middle), let card = frames[id],
              card.height < height * 0.75 else { return }
        // Leave the introduction freely readable and don't pull a tall card
        // away while the reader is scrolling through its text.
        guard abs(card.midY - middle) <= min(height * 0.20, max(54, card.height * 0.65)) else { return }
        target.rect.origin.y = min(context.contentSize.height - height, max(0, card.midY - line))
    }
}

private struct StudyReading: Equatable {
    var id: String?
    var legacyOffset: CGFloat = 0
}

private struct StudyScrollPhase: ViewModifier {
    @Binding var moving: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in moving = phase != .idle }
        } else {
            content
        }
    }
}

/// Reading position is local visual state. This view cannot write to the
/// journey, change which practice comes next, or complete a step.
struct StudyMilestones<Heading: View, Row: View>: View {
    let steps: [StudyStep]
    let nextID: String?
    let reload: () async -> Void
    @ViewBuilder let heading: (UnitPoint) -> Heading
    @ViewBuilder let row: (StudyStep, Bool) -> Row
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var size
    @Namespace private var viewport
    @Namespace private var stack
    @State private var frames: [String: CGRect] = [:]
    @State private var reading = StudyReading()
    @State private var moving = false
    @State private var settled: String?
    @State private var stroke: CGFloat = 0

    private var gentle: Bool { still || voiceOver || size.isAccessibilitySize }
    private var stops: StudyStops { StudyStops(frames: frames, enabled: !gentle) }

    var body: some View {
        GeometryReader { area in
            let height = area.size.height
            ScrollView {
                column(height: height)
            }
            .coordinateSpace(name: viewport)
            .scrollTargetBehavior(stops)
            .modifier(StudyScrollPhase(moving: $moving))
            .refreshable { await reload() }
            .accessibilityIdentifier("study.route.list")
            .onPreferenceChange(StudyFrames.self) { next in
                guard frames != next else { return }
                frames = next
                if reading.id.flatMap({ next[$0] }) == nil {
                    let stops = StudyStops(frames: next, enabled: !gentle)
                    reading = StudyReading(id: stops.nearest(to: stops.readingLine(height)))
                }
            }
            .task(id: moving ? nil : reading) { await drawLine() }
        }
    }

    private func column(height: CGFloat) -> some View {
        let positions = stops
        let window = viewport
        let line = positions.readingLine(height)
        return VStack(alignment: .leading, spacing: 0) {
            heading(positions.anchor(for: nextID, height: height))
            ForEach(steps) { step in
                row(step, step.id == reading.id)
                    .accessibilityIdentifier("study.route.step.\(step.term + 1)")
                    .accessibilityValue(settled == step.id && !voiceOver ? "当前阅读位置" : "")
                    .padding(.vertical, 7)
                    .background {
                        GeometryReader { cell in
                            Color.clear.preference(key: StudyFrames.self,
                                value: [step.id: cell.frame(in: .named(stack))])
                        }
                    }
                    .id(step.id)
            }
        }
        .background(alignment: .topLeading) { rail }
        .coordinateSpace(name: stack)
        .padding(.horizontal, 18).padding(.bottom, tail(height))
        .onGeometryChange(for: StudyReading.self) { proxy in
            let offset = -proxy.frame(in: .named(window)).minY
            let nearest = positions.nearest(to: offset + line)
            if #available(iOS 18.0, *) { return StudyReading(id: nearest) }
            // Older systems lack a scroll phase, so a moving offset cancels
            // the brief rest period, even while the nearest card is unchanged.
            return StudyReading(id: nearest, legacyOffset: offset.rounded())
        } action: { next in reading = next }
    }

    // Allow the last semester to reach the same reading position as the rest.
    private func tail(_ height: CGFloat) -> CGFloat {
        guard !gentle, height > 260, let last = steps.last, let box = frames[last.id],
              box.maxY > height else { return 12 }
        return max(12, height - stops.readingLine(height) - box.height / 2)
    }

    @ViewBuilder private var rail: some View {
        if !size.isAccessibilitySize, let first = steps.first, let last = steps.last,
           let start = frames[first.id], let end = frames[last.id] {
            let top = start.minY + 7
            let x = start.minX + 14
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.move(to: CGPoint(x: x, y: top))
                    path.addLine(to: CGPoint(x: x, y: end.midY))
                }.stroke(UniColor.mist, lineWidth: 2)
                if let index = steps.firstIndex(where: { $0.id == reading.id }),
                   let current = frames[steps[index].id] {
                    let previous = index == 0 ? top : (frames[steps[index - 1].id]?.midY ?? current.minY)
                    Path { path in
                        path.move(to: CGPoint(x: x, y: previous))
                        path.addLine(to: CGPoint(x: x, y: current.midY))
                    }
                    .trim(from: 0, to: stroke)
                    .stroke(UniInsetAccent.graphite.illustration, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func drawLine() async {
        guard !Task.isCancelled else { return }
        settled = nil
        stroke = 0
        guard !moving, let id = reading.id, !Task.isCancelled else { return }
        if gentle {
            stroke = 1
        } else {
            do {
                try await Task.sleep(for: .milliseconds(95))
                guard reading.id == id, !moving, !Task.isCancelled else { return }
                withAnimation(UniMotion.transition) { stroke = 1 }
                try await Task.sleep(for: .milliseconds(325))
            } catch { return }
        }
        if !Task.isCancelled, !moving, reading.id == id { settled = id }
    }
}

struct StudyMilestoneLabel: View {
    let step: StudyStep
    let next: Bool
    let currentTerm: Bool
    let progress: StudyProgress?
    let minutes: Int?
    let reading: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size
    private var done: Bool { progress?.state == .done }

    var body: some View {
        HStack(spacing: 12) {
            if !size.isAccessibilitySize { marker }
            VStack(alignment: .leading, spacing: 7) {
                terms
                HStack(spacing: 8) {
                    Text(step.title).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                        .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
                }
                if next || done || progress?.state == .active {
                    Text(progress?.outcome ?? progress?.intention ?? step.task)
                        .font(.subheadline).lineSpacing(3).foregroundStyle(UniColor.secondary)
                        .lineLimit(size.isAccessibilitySize ? nil : 4)
                }
                if let minutes {
                    Text("投入 \(minutes) 分钟").font(.footnote.weight(.medium))
                        .foregroundStyle(UniColor.link).monospacedDigit()
                }
            }
            .padding(15)
            .uniInsetCard(.graphite, radius: 19, highlighted: reading)
        }
        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .animation(still || size.isAccessibilitySize ? nil : UniMotion.change, value: reading)
    }

    // Only a recorded completion gets a checkmark. The ring means reading.
    private var marker: some View {
        ZStack {
            Circle().fill(UniColor.surface)
            Circle().fill(done ? UniColor.actionFill : UniColor.link.opacity(reading ? 0.13 : 0.045))
            Circle().strokeBorder(UniInsetAccent.graphite.bright.opacity(reading ? 0.85 : 0), lineWidth: 1.5)
            if done {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(UniColor.actionInk)
            } else {
                Text("\(step.term + 1)").font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(reading ? UniColor.link : UniColor.secondary)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }

    private var terms: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                     : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Text(studyTerm(step.term) + (currentTerm ? " · 本学期" : ""))
                .font(.footnote.weight(.medium)).foregroundStyle(UniColor.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if next {
                Text("下一项").font(.caption.weight(.semibold)).foregroundStyle(UniColor.link)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(UniColor.link.opacity(0.075), in: Capsule())
            } else if let progress {
                Text(progress.state.label).font(.caption.weight(.medium))
                    .foregroundStyle(done ? UniColor.link : UniColor.secondary)
            } else if step.minutes > 0 {
                Text("预计 \(step.minutes) 分钟").font(.caption).foregroundStyle(UniColor.secondary)
                    .monospacedDigit()
            }
        }
    }
}
