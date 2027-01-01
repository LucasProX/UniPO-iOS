import SwiftUI
import UIKit
import UniPOCore

/// The two drums share a single draft. Out-of-range local times (including
/// skipped DST minutes) are never selectable, even during a fast swipe.
struct UniTimeWheel: View {
    @Binding var draft: Date
    let window: CampusDateWindow
    @Binding var invalidTime: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 22
    private var step: CGFloat { max(46, min(72, size * 1.9)) }

    var body: some View {
        let hour = window.calendar.component(.hour, from: draft)
        let minute = window.calendar.component(.minute, from: draft)
        let hours = (0..<24).filter { window.choosing(hour: $0, on: draft) != nil }
        let minutes = (0..<60).filter { window.choosing(hour: hour, minute: $0, on: draft) != nil }
        HStack(spacing: 0) {
            drum("小时", choices: hours, value: hour) { n in
                choose(window.choosing(hour: n, on: draft))
            }
            Text("∶").uniFont(23, weight: .bold).foregroundStyle(UniColor.link)
                .accessibilityHidden(true)
            drum("分钟", choices: minutes, value: minute) { n in
                choose(window.choosing(hour: window.calendar.component(.hour, from: draft), minute: n, on: draft))
            }
        }
        .frame(height: step * 5)
        .background {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(UniColor.link.opacity(0.095)).frame(height: step)
                .padding(.horizontal, 5)
        }
        .padding(10)
        .uniInsetCard(.graphite, radius: 24)
        .padding(.horizontal, 18)
    }

    private func choose(_ candidate: Date?) {
        guard let candidate, window.bounds.contains(candidate) else { return }
        invalidTime = false
        draft = candidate
    }

    private func drum(_ title: String, choices: [Int], value: Int,
                      onSelect: @escaping (Int) -> Void) -> some View {
        MinuteDrum(numbers: choices, selected: value, step: step, fontSize: min(38, size),
                   reduced: reduced, onSelect: onSelect)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(title == "小时" ? "time.hour" : "time.minute")
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(String(format: "%02d", value)))
            .accessibilityAdjustableAction { direction in
                guard let current = choices.firstIndex(of: value) else { return }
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
    let step: CGFloat
    let fontSize: CGFloat
    let reduced: Bool
    let onSelect: (Int) -> Void

    func makeUIView(context: Context) -> DrumScroll {
        let scroll = DrumScroll()
        scroll.delegate = scroll
        scroll.showsVerticalScrollIndicator = false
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

    final class DrumScroll: UIScrollView, UIScrollViewDelegate {
        private var source: MinuteDrum?
        private var labels: [UILabel] = []
        private var index = -1
        private var changing = false
        private var lastSize = CGSize.zero
        private let feedback = UISelectionFeedbackGenerator()

        func configure(_ updated: MinuteDrum) {
            let rebuild = source?.numbers != updated.numbers || source?.step != updated.step ||
                source?.fontSize != updated.fontSize
            let shouldAlign = rebuild || source == nil || source?.selected != updated.selected
            source = updated
            guard let i = updated.numbers.firstIndex(of: updated.selected) else { return }
            if rebuild {
                labels.forEach { $0.removeFromSuperview() }
                labels = updated.numbers.map { number in
                    let item = UILabel()
                    item.text = String(format: "%02d", number)
                    item.font = .monospacedDigitSystemFont(ofSize: updated.fontSize, weight: .semibold)
                    item.textAlignment = .center
                    item.isUserInteractionEnabled = false
                    item.isAccessibilityElement = false
                    addSubview(item)
                    return item
                }
                setNeedsLayout()
            }
            if shouldAlign && (index != i || rebuild) {
                changing = true
                index = i
                contentSize = CGSize(width: 0, height: CGFloat(labels.count + 4) * updated.step)
                setContentOffset(CGPoint(x: 0, y: CGFloat(i) * updated.step), animated: false)
                changing = false
            }
            styleNumbers()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let source else { return }
            let step = source.step
            if lastSize != bounds.size || labels.first?.bounds.height != step {
                changing = true
                lastSize = bounds.size
                for (n, label) in labels.enumerated() {
                    label.transform = .identity
                    label.frame = CGRect(x: 0, y: CGFloat(n + 2) * step, width: bounds.width, height: step)
                }
                if index >= 0 { contentOffset = CGPoint(x: 0, y: CGFloat(index) * step) }
                changing = false
            }
            styleNumbers()
        }

        private func styleNumbers() {
            guard let source, !labels.isEmpty else { return }
            let position = contentOffset.y / source.step
            let center = nearest(contentOffset.y)
            let active = UIColor(UniColor.link)
            let adjacent = UIColor(UniColor.secondary)
            // Limit per-frame work to the five visible labels and one extra
            // row on either side, including at the edges of a bounded hour.
            for n in max(0, center - 3)...min(labels.count - 1, center + 3) {
                let label = labels[n]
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

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            guard let source else { return }
            targetContentOffset.pointee.y = CGFloat(nearest(targetContentOffset.pointee.y)) * source.step
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !changing, let source else { return }
            let next = nearest(contentOffset.y)
            guard index != next, source.numbers.indices.contains(next) else { return }
            index = next
            if isTracking || isDecelerating { feedback.selectionChanged() }
            source.onSelect(source.numbers[next])
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle() }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }

        private func settle() {
            guard let source else { return }
            let target = CGFloat(nearest(contentOffset.y)) * source.step
            if abs(target - contentOffset.y) > 0.25 {
                setContentOffset(CGPoint(x: 0, y: target), animated: !source.reduced)
            }
        }

        @objc func picked(_ tap: UITapGestureRecognizer) {
            guard let source else { return }
            let n = nearest(tap.location(in: self).y - source.step * 2.5)
            setContentOffset(CGPoint(x: 0, y: CGFloat(n) * source.step), animated: !source.reduced)
        }
    }
}
