import SwiftUI
import UniPOCore

/// A single, stable baseline below a writer. Dates, tags and image uploads
/// do not consume this budget. The same UTF-16 limit gates submission.
public struct UniWritingMeter: View {
    private let label: String
    private let reading: WritingLimit
    private let quiet: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .footnote) private var diameter: CGFloat = 16

    public init(_ label: String, text: String, limit: Int, quiet: Bool = false) {
        self.label = label
        self.reading = WritingLimit(text, limit: limit)
        self.quiet = quiet
    }

    private var tint: Color {
        if reading.over { return UniColor.danger }
        return reading.approaching ? UniColor.warmLabel : UniColor.secondary
    }
    private var message: String {
        if reading.over { return label + "超出 \(-reading.remaining)" }
        if reading.remaining == 0 { return label + "已满" }
        if reading.approaching { return label + "还可写 \(reading.remaining)" }
        return "\(reading.used) / \(reading.limit)"
    }
    private var accessibilitySummary: String {
        let used = "已用 \(reading.used)，上限 \(reading.limit)"
        return reading.over ? used + "，超出 \(-reading.remaining)" : used + "，剩余 \(reading.remaining)"
    }

    public var body: some View {
        if !quiet || reading.approaching {
            HStack(alignment: .center, spacing: 6) {
                ZStack {
                    Circle().stroke(UniColor.tertiary.opacity(contrast == .increased ? 0.65 : 0.22), lineWidth: 2)
                    Circle().trim(from: 0, to: CGFloat(reading.ratio))
                        .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if reading.over {
                        Image(systemName: "exclamationmark").font(.system(size: min(diameter * 0.64, 14), weight: .bold))
                    }
                }
                .frame(width: diameter, height: diameter).padding(1)
                Text(message).font(.caption.weight(reading.approaching ? .semibold : .regular))
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    .contentTransition(reduced ? .identity : .numericText(value: Double(reading.used)))
            }
            .foregroundStyle(tint)
            .animation(reduced ? nil : UniMotion.feedback, value: reading.used)
            .sensoryFeedback(.warning, trigger: reading.over) { was, now in now && !was }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label + "字数"))
            .accessibilityValue(Text(accessibilitySummary))
        }
    }
}

/// Value checks are local. The control never inserts, truncates or reformats
/// the user's text and does not send it to a service while editing.
public struct UniAmountStatus: View {
    private let amount: String
    private let valid: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    public init(_ amount: String) {
        self.amount = amount
        self.valid = CampusMoney.cents(amount) != nil
    }

    public var body: some View {
        ZStack {
            if !amount.isEmpty {
                Image(systemName: valid ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(valid ? UniColor.ink : UniColor.danger)
                    .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.8)))
                    .id(valid)
            }
        }
        .frame(width: 19, height: 19)
        .animation(reduced ? nil : UniMotion.change, value: valid)
        .animation(reduced ? nil : UniMotion.feedback, value: amount.isEmpty)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// One tick per verified slot, including any already attached to a restored draft.
/// The full track only acknowledges the photos. Publishing has its own receipt.
public struct UniPhotoTransfer: View {
    private let ready: Int
    private let total: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var size

    public init(ready: Int, total: Int) {
        self.total = max(0, total)
        self.ready = min(max(0, ready), max(0, total))
    }

    public var body: some View {
        if total > 0 {
            HStack(spacing: 10) {
                Image(systemName: ready == total ? "checkmark.circle.fill" : "icloud.and.arrow.up")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 24, height: 24)
                    .contentTransition(.opacity)
                Text("照片就绪").font(.footnote.weight(.medium))
                if !size.isAccessibilitySize {
                    UniMeter(value: Double(ready), total: Double(total))
                        .frame(maxWidth: 136).tint(UniColor.ink)
                }
                Spacer(minLength: 2)
                Text("\(ready) / \(total)").font(.footnote.monospacedDigit())
                    .contentTransition(reduced ? .identity : .numericText(value: Double(ready)))
            }
            .foregroundStyle(UniColor.ink)
            .animation(reduced ? nil : UniMotion.transition, value: ready)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("照片就绪")
            .accessibilityValue(Text("\(ready) 张，共 \(total) 张"))
            .accessibilityIdentifier("photos.upload.progress")
            .allowsHitTesting(false)
        }
    }
}
