import SwiftUI
import UIKit
import UniPOCore

/// All five drums share a temporary civil date. Changing the month preserves
/// the preferred day across shorter months. Changing the date preserves the
/// clock unless a boundary clips it or the local time does not exist.
struct UniTimeWheel: View {
    @Binding var draft: Date
    let window: CampusDateWindow
    let active: Bool
    let choosingDate: Bool
    let preserveTime: Bool
    @Binding var preferredDay: Int
    @Binding var preferredClock: Date
    @Binding var invalidTime: Bool
    @Binding var drags: Set<UUID>
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 22
    private var step: CGFloat { max(46, min(72, size * 1.9)) }

    var body: some View {
        HStack(spacing: 0) {
            if choosingDate { dateDrums } else { clockDrums }
        }
        .frame(height: step * 5)
        .background {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(UniColor.link.opacity(0.072)).frame(height: step)
                .padding(.horizontal, 5)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var dateDrums: some View {
        let year = window.calendar.component(.year, from: draft)
        let month = window.calendar.component(.month, from: draft)
        let day = window.calendar.component(.day, from: draft)
        drum("年", id: "date.year", choices: Array(window.years), value: year) { pick(year: $0) }
        drum("月", id: "date.month", choices: window.months(in: year), value: month) { pick(month: $0) }
        drum("日", id: "date.day", choices: window.days(in: year, month: month), value: day) { pick(day: $0) }
    }

    @ViewBuilder private var clockDrums: some View {
        let hour = window.calendar.component(.hour, from: draft)
        let minute = window.calendar.component(.minute, from: draft)
        let span = window.calendar.dateInterval(of: .day, for: draft)
        let unrestricted = span.map {
            $0.duration == 86400 && $0.start >= window.bounds.lowerBound && $0.end <= window.bounds.upperBound
        } ?? false
        let hours = unrestricted ? Array(0..<24) : (0..<24).filter { window.choosing(hour: $0, on: draft) != nil }
        let minutes = unrestricted ? Array(0..<60) : (0..<60).filter {
            window.choosing(hour: hour, minute: $0, on: draft) != nil
        }
        drum("小时", id: "time.hour", choices: hours, value: hour) { n in
            chooseClock(window.choosing(hour: n, on: draft))
        }
        Text("∶").uniFont(23, weight: .bold).foregroundStyle(UniColor.ink)
            .accessibilityHidden(true)
        drum("分钟", id: "time.minute", choices: minutes, value: minute) { n in
            chooseClock(window.choosing(hour: window.calendar.component(.hour, from: draft), minute: n, on: draft))
        }
    }

    private func pick(year: Int? = nil, month: Int? = nil, day: Int? = nil) {
        guard active else { return }
        let y = year ?? window.calendar.component(.year, from: draft)
        let m = month ?? window.calendar.component(.month, from: draft)
        guard let civil = window.wheelDay(year: y, month: m, day: day ?? preferredDay) else { return }
        if let day { preferredDay = day }
        if let chosen = window.choosing(day: civil, preserving: preferredClock) {
            draft = chosen
            invalidTime = false
        } else {
            draft = window.clamp(window.calendar.startOfDay(for: civil))
            invalidTime = preserveTime
        }
    }

    private func chooseClock(_ candidate: Date?) {
        guard active, let candidate, window.bounds.contains(candidate) else { return }
        invalidTime = false
        preferredClock = candidate
        draft = candidate
    }

    private func drum(_ title: String, id: String, choices: [Int], value: Int,
                      onSelect: @escaping (Int) -> Void) -> some View {
        MinuteDrum(numbers: choices, selected: value, suffix: choosingDate ? title : "",
                   step: step, fontSize: min(choosingDate ? 30 : 38, size),
                   reduced: reduced, active: active, drags: $drags, onSelect: onSelect)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(id)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(String(format: "%02d", value)))
            .accessibilityAdjustableAction { direction in
                guard active, drags.isEmpty, let current = choices.firstIndex(of: value) else { return }
                let index = current + (direction == .increment ? 1 : -1)
                if choices.indices.contains(index) { onSelect(choices[index]) }
            }
    }
}

/// A scroll view supplies native momentum and interruption. Only the final
/// target is quantized. The editor remains untouched until the user confirms.
private struct MinuteDrum: UIViewRepresentable {
    let numbers: [Int]
    let selected: Int
    let suffix: String
    let step: CGFloat
    let fontSize: CGFloat
    let reduced: Bool
    let active: Bool
    @Binding var drags: Set<UUID>
    let onSelect: (Int) -> Void

    func makeUIView(context: Context) -> DrumScroll {
        let scroll = DrumScroll()
        scroll.delegate = scroll
        scroll.showsVerticalScrollIndicator = false
        scroll.scrollsToTop = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.clipsToBounds = true
        scroll.decelerationRate = .init(rawValue: 0.994)
        scroll.isAccessibilityElement = false
        scroll.accessibilityElementsHidden = true
        scroll.addGestureRecognizer(UITapGestureRecognizer(target: scroll, action: #selector(DrumScroll.picked(_:))))
        return scroll
    }

    func updateUIView(_ uiView: DrumScroll, context: Context) {
        uiView.configure(self)
    }

    static func dismantleUIView(_ uiView: DrumScroll, coordinator: ()) {
        uiView.detach()
    }

    final class DrumScroll: UIScrollView, UIScrollViewDelegate {
        private var source: MinuteDrum?
        private var labels: [UILabel] = []
        private var index = -1
        private var changing = false
        private var lastSize = CGSize.zero
        private let feedback = UISelectionFeedbackGenerator()
        private var dragID: UUID?
        private var snapping = false
        private var recovery: Task<Void, Never>?

        func configure(_ updated: MinuteDrum) {
            let rebuild = source?.numbers != updated.numbers || source?.suffix != updated.suffix || source?.step != updated.step ||
                source?.fontSize != updated.fontSize
            let revoked = dragID.map { !updated.drags.contains($0) } ?? false
            let reset = rebuild || revoked || source?.active != updated.active || source?.reduced != updated.reduced
            let external = source?.selected != updated.selected &&
                updated.numbers.firstIndex(of: updated.selected) != index
            changing = true
            defer { changing = false }
            if reset || external {
                // The other drum can change the range, e.g. in the final hour
                // of a bounded deadline. Do not keep scrolling the old labels.
                releaseDrag(deferred: true)
                if isDragging || isDecelerating { isScrollEnabled = false }
            }
            source = updated
            if isScrollEnabled != updated.active { isScrollEnabled = updated.active }
            guard let i = updated.numbers.firstIndex(of: updated.selected) else {
                labels.forEach { $0.removeFromSuperview() }
                labels = []
                index = -1
                isScrollEnabled = false
                return
            }
            if rebuild {
                labels.forEach { $0.removeFromSuperview() }
                // One year drum can span thousands of years. Only create a
                // handful of labels and recycle them as they leave the view.
                labels = updated.numbers.prefix(9).map { _ in
                    let item = UILabel()
                    item.font = .monospacedDigitSystemFont(ofSize: updated.fontSize, weight: .semibold)
                    item.adjustsFontSizeToFitWidth = true
                    item.minimumScaleFactor = 0.55
                    item.textAlignment = .center
                    item.isUserInteractionEnabled = false
                    item.isAccessibilityElement = false
                    addSubview(item)
                    return item
                }
                setNeedsLayout()
            }
            if reset || external {
                index = i
                contentSize = CGSize(width: 0, height: CGFloat(updated.numbers.count + 4) * updated.step)
                setContentOffset(CGPoint(x: 0, y: CGFloat(i) * updated.step), animated: false)
            }
            styleNumbers()
        }

        func detach() {
            delegate = nil
            releaseDrag(deferred: true)
            source = nil
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let source else { return }
            let step = source.step
            if lastSize != bounds.size || labels.first?.bounds.height != step {
                changing = true
                lastSize = bounds.size
                if index >= 0 { contentOffset = CGPoint(x: 0, y: CGFloat(index) * step) }
                changing = false
            }
            styleNumbers()
        }

        private func styleNumbers() {
            guard let source, !labels.isEmpty, labels.count <= source.numbers.count else { return }
            let position = contentOffset.y / source.step
            let center = nearest(contentOffset.y)
            let active = UIColor(UniColor.link)
            let adjacent = UIColor(UniColor.secondary)
            let start = max(0, min(source.numbers.count - labels.count, center - labels.count / 2))
            for n in start..<(start + labels.count) {
                let label = labels[n % labels.count]
                if label.tag != n + 1 {
                    label.tag = n + 1
                    let number = source.numbers[n]
                    label.text = source.suffix.isEmpty ? String(format: "%02d", number) : "\(number)" + source.suffix
                }
                label.bounds = CGRect(x: 0, y: 0, width: max(1, bounds.width - 4), height: source.step)
                label.center = CGPoint(x: bounds.width / 2, y: (CGFloat(n) + 2.5) * source.step)
                let distance = min(2.5, abs(CGFloat(n) - position))
                label.textColor = index == n ? active : adjacent
                label.alpha = distance < 0.5 ? 1 : max(0.22, 0.94 - distance * 0.26)
                let k = source.reduced ? 1 : 1 - distance * 0.12
                label.transform = CGAffineTransform(scaleX: k, y: k)
            }
        }

        private func nearest(_ offset: CGFloat) -> Int {
            guard let source else { return 0 }
            return min(max(0, source.numbers.count - 1), max(0, Int((offset / source.step).rounded())))
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            guard !changing, let source, source.active else { return }
            // One finger can pick up a decelerating drum while the other
            // drum is still moving. Never unlock that other drum.
            let id = UUID()
            source.drags.insert(id)
            releaseDrag()
            dragID = id
            feedback.prepare()
            recoverIfInterrupted(id)
        }

        private func releaseDrag(deferred: Bool = false) {
            recovery?.cancel()
            recovery = nil
            snapping = false
            guard let id = dragID, let source else { return }
            dragID = nil
            let drags = source.$drags
            // SwiftUI can rebuild or dismantle this representable from its
            // own update. Remove only this gesture's token after that pass.
            if deferred {
                Task { @MainActor in
                    if drags.wrappedValue.contains(id) { drags.wrappedValue.remove(id) }
                }
            } else if drags.wrappedValue.contains(id) {
                drags.wrappedValue.remove(id)
            }
        }

        // UIKit may omit an end callback when a finger interrupts momentum.
        // Only monitor the current gesture, never an idle or off-screen drum.
        private func recoverIfInterrupted(_ id: UUID) {
            recovery = Task { @MainActor [weak self] in
                var idle = 0
                var lastPosition: CGFloat?
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    guard let self, self.dragID == id else { return }
                    guard self.window != nil, self.source?.drags.contains(id) == true else {
                        self.releaseDrag()
                        return
                    }
                    let y = self.contentOffset.y
                    let moving = lastPosition.map { abs($0 - y) > 0.05 } ?? true
                    lastPosition = y
                    let pan = self.panGestureRecognizer.state
                    if self.isTracking || pan == .began || pan == .changed || moving {
                        idle = 0
                        continue
                    }
                    idle += 1
                    if (self.snapping || self.isDecelerating) && idle < 4 { continue }
                    self.settle(animated: false)
                    return
                }
            }
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            guard let source else { return }
            targetContentOffset.pointee.y = CGFloat(nearest(targetContentOffset.pointee.y)) * source.step
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            // A tap commits one target immediately. Its visual interpolation
            // is not a sequence of edits to every intervening minute.
            guard !changing, !snapping, let id = dragID, let source,
                  source.active, source.drags.contains(id) else { return }
            let next = nearest(contentOffset.y)
            guard index != next, source.numbers.indices.contains(next) else { return }
            index = next
            if isTracking || isDecelerating { feedback.selectionChanged() }
            source.onSelect(source.numbers[next])
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(animated: true) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            if !isDragging && !isTracking { settle(animated: true) }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            if snapping && !isDragging { settle(animated: false) }
        }

        private func settle(animated: Bool) {
            guard !changing, let id = dragID, let source else { return }
            guard source.active && source.drags.contains(id) else { releaseDrag(); return }
            if !snapping { scrollViewDidScroll(self) }
            let target = CGFloat(index) * source.step
            if abs(target - contentOffset.y) > 0.25 {
                snapping = animated && !source.reduced
                setContentOffset(CGPoint(x: 0, y: target), animated: snapping)
                if snapping { return }
            }
            releaseDrag()
        }

        @objc func picked(_ tap: UITapGestureRecognizer) {
            guard tap.state == .ended, !changing, let source, source.active else { return }
            let n = nearest(tap.location(in: self).y - source.step * 2.5)
            guard source.numbers.indices.contains(n) else { return }
            releaseDrag()
            if index != n {
                index = n
                source.onSelect(source.numbers[n])
            }
            setContentOffset(CGPoint(x: 0, y: CGFloat(n) * source.step), animated: !source.reduced)
            styleNumbers()
        }
    }
}
