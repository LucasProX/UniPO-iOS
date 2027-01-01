import SwiftUI
import UniPOUI

/// For messages use the verified MIME, for channel resources use the API's
/// filename. Never infer a file type from a user-editable display title.
enum CampusDocumentFormat {
    case pdf, text, markdown, other

    init(mime: String?) {
        switch mime {
        case "application/pdf": self = .pdf
        case "text/markdown": self = .markdown
        case "text/plain": self = .text
        default: self = .other
        }
    }

    init(suffix: String?) {
        switch suffix?.lowercased() {
        case "pdf": self = .pdf
        case "md": self = .markdown
        case "txt": self = .text
        default: self = .other
        }
    }

    var abbreviation: String? {
        switch self {
        case .pdf: return "PDF"
        case .text: return "TXT"
        case .markdown: return "MD"
        case .other: return nil
        }
    }

    var title: String {
        switch self {
        case .pdf: return "PDF 文档"
        case .text: return "纯文本"
        case .markdown: return "Markdown 笔记"
        case .other: return "文件"
        }
    }

    var tone: UniInsetAccent {
        switch self {
        case .pdf: return .rose
        case .text: return .aqua
        case .markdown: return .graphite
        case .other: return .neutral
        }
    }
}

struct CampusDocumentGlyph: View {
    let format: CampusDocumentFormat
    let height: CGFloat

    var body: some View {
        let w = height * 0.8
        let fold = height * 0.25
        let r = height * 0.13
        let tone = format.tone
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: r, y: 0))
                p.addLine(to: CGPoint(x: w - fold, y: 0))
                p.addLine(to: CGPoint(x: w, y: fold))
                p.addLine(to: CGPoint(x: w, y: height - r))
                p.addQuadCurve(to: CGPoint(x: w - r, y: height), control: CGPoint(x: w, y: height))
                p.addLine(to: CGPoint(x: r, y: height))
                p.addQuadCurve(to: CGPoint(x: 0, y: height - r), control: CGPoint(x: 0, y: height))
                p.addLine(to: CGPoint(x: 0, y: r))
                p.addQuadCurve(to: CGPoint(x: r, y: 0), control: .zero)
                p.closeSubpath()
            }
            .fill(tone.illustration)
            .shadow(color: tone.bright.opacity(0.24), radius: 2.5, y: 2)
            Path { p in
                p.move(to: CGPoint(x: w - fold, y: 0))
                p.addLine(to: CGPoint(x: w, y: fold))
                p.addLine(to: CGPoint(x: w - fold + r, y: fold))
                p.addQuadCurve(to: CGPoint(x: w - fold, y: fold - r),
                               control: CGPoint(x: w - fold, y: fold))
                p.closeSubpath()
            }
            .fill(Color.white.opacity(0.68))
            VStack(alignment: .leading, spacing: height * 0.07) {
                Capsule().frame(width: w * 0.37, height: 2)
                Capsule().frame(width: w * 0.55, height: 2)
            }
            .foregroundStyle(Color.white.opacity(0.86))
            .offset(x: w * 0.16, y: height * 0.22)
            if let mark = format.abbreviation {
                Text(verbatim: mark).font(.system(size: height * 0.217, weight: .heavy, design: .rounded))
                    .foregroundStyle(tone.ink).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: w * 0.88, height: height * 0.34)
                    .background(UniColor.surface, in: RoundedRectangle(cornerRadius: r * 0.68, style: .continuous))
                    .shadow(color: Color.black.opacity(0.12), radius: 1.5, y: 1)
                    .offset(x: -w * 0.07, y: height * 0.51)
            }
        }
        .frame(width: w, height: height).padding(.leading, 2)
        .accessibilityHidden(true)
    }
}

/// The parent holds one ID per list. A tap affects no request, download or
/// membership state, and there is no second copy of the original metadata.
struct FileInfoToggle: View {
    let id: Int64
    @Binding var selection: Int64?
    let identifier: String
    var kind = "文件"
    @Environment(\.accessibilityReduceMotion) private var still
    private var expanded: Bool { id == selection }

    var body: some View {
        Button {
            withAnimation(still ? nil : (expanded ? UniMotion.fold : UniMotion.expand)) {
                selection = expanded ? nil : id
            }
        } label: {
            HStack(spacing: 4) {
                Text(expanded ? "收起" : "详情")
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    .rotationEffect(.degrees(expanded ? 180 : 0)).accessibilityHidden(true)
            }
            .font(.footnote.weight(.medium)).foregroundStyle(UniColor.link)
            .frame(minWidth: 48, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton())
        .accessibilityLabel((expanded ? "收起" : "展开") + kind + "详情")
        .accessibilityValue(expanded ? "已展开" : "已收起")
        .accessibilityHint("在当前列表查看" + kind + "信息")
        .accessibilityIdentifier(identifier)
    }
}

/// Use one interactive transaction, so a second tap reverses the current motion
/// immediately. No delayed tasks can reintroduce a row after a permission change.
private struct FileFactReveal: ViewModifier, Animatable {
    let start: Double
    var animatableData: Double

    func body(content: Content) -> some View {
        let amount = min(1, max(0, (animatableData - start) / (1 - start)))
        content.opacity(amount).offset(y: -7 * CGFloat(1 - amount))
    }
}

struct FileFacts: View {
    let expanded: Bool
    let tone: UniInsetAccent
    let title: String
    let subtitle: String?
    let time: String
    let type: String
    let identifier: String
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var size

    private func reveal(_ start: Double) -> AnyTransition {
        guard !still else { return .identity }
        return .modifier(active: FileFactReveal(start: start, animatableData: 0),
                         identity: FileFactReveal(start: start, animatableData: 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if expanded {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !size.isAccessibilitySize {
                        Image(systemName: "info.circle").foregroundStyle(tone.ink).accessibilityHidden(true)
                    }
                    Text(verbatim: title).foregroundStyle(UniColor.ink)
                        .accessibilityIdentifier(identifier).textSelection(.enabled)
                }
                .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                .transition(reveal(0))
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle).font(.footnote).foregroundStyle(UniColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(3).textSelection(.enabled)
                        .transition(reveal(0.19))
                }
                let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                              : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(type).font(.caption.weight(.semibold)).foregroundStyle(tone.ink)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tone.bright.opacity(0.08), in: Capsule())
                    if !time.isEmpty {
                        Text(time).font(.caption).monospacedDigit().foregroundStyle(UniColor.secondary)
                    }
                }.transition(reveal(0.35))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(expanded ? 11 : 0)
        .background(tone.bright.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .clipped()
        .privacySensitive()
    }
}
