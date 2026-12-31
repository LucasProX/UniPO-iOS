import SwiftUI
import UniPOCore
import UniPOUI

extension LetterStamp {
    var letterSymbol: String {
        switch self {
        case .heart: return "heart"
        case .thanks: return "hands.clap"
        case .meet: return "person.2"
        case .wish: return "star"
        }
    }
}

/// The same printed mark appears on the published letter and the manuscript.
/// Never use it on closed envelopes in the review queue.
struct MailStamp: View {
    let stamp: LetterStamp
    var expanded = false

    var body: some View {
        let width: CGFloat = expanded ? 41 : 34
        let height = width * 1.19
        ZStack {
            Rectangle().fill(UniColor.link.opacity(0.07))
            Rectangle().strokeBorder(UniColor.link.opacity(0.58),
                                     style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
            Rectangle().strokeBorder(UniColor.link.opacity(0.24), lineWidth: 0.7).padding(4)
            Image(systemName: stamp.letterSymbol)
                .font(.system(size: expanded ? 18 : 15, weight: .regular)).foregroundStyle(UniColor.link)
        }
        .frame(width: width, height: height)
        .rotationEffect(.degrees(5))
        .padding(.leading, 20)
        .overlay(alignment: .leading) {
            Canvas { context, bounds in
                var waves = Path()
                for line in 0..<3 {
                    let y = CGFloat(line) * 4 + 3
                    waves.move(to: CGPoint(x: 0, y: y))
                    waves.addCurve(to: CGPoint(x: bounds.width, y: y - 1),
                                   control1: CGPoint(x: 9, y: y - 6), control2: CGPoint(x: 20, y: y + 4))
                }
                context.stroke(waves, with: .color(UniColor.secondary.opacity(0.42)), lineWidth: 0.8)
            }
            .frame(width: 31, height: 16).offset(y: 5)
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct MailLandscape: View {
    var inDirectory = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: 13) {
            VStack(alignment: .leading, spacing: 5) {
                Text(inDirectory ? "表白墙" : "写一封信")
                    .font(.system(.title3, design: .serif, weight: .semibold)).foregroundStyle(UniColor.ink)
                Text(inDirectory ? "校园来信" : "公开署名，审核后刊登")
                    .font(.footnote).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: inDirectory ? "envelope.open" : "pencil.line")
                .font(.title3.weight(.medium)).foregroundStyle(UniColor.link)
                .frame(width: 46, height: 46)
                .background(UniColor.link.opacity(0.08), in: Circle())
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, size.isAccessibilitySize ? 18 : 14).contentShape(Rectangle())
    }
}

struct MailHeading: View {
    let post: PostView
    var expanded = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 9))
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                layout {
                    Text(post.stamp.rawValue).foregroundStyle(UniColor.link).fontWeight(.semibold)
                    Text(RelativeTime.text(from: post.publishedAt ?? post.createdAt))
                        .foregroundStyle(UniColor.tertiary)
                }.font(.caption)
                Text(post.letterHeading)
                    .font(.system(expanded ? .title2 : .headline, design: .serif, weight: .semibold))
                    .foregroundStyle(UniColor.ink).lineLimit(expanded || size >= .xxLarge ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if size < .xxLarge {
                MailStamp(stamp: post.stamp, expanded: expanded).padding(.trailing, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, expanded ? 6 : 2)
    }
}

struct LetterPaper: View {
    @Binding var title: String
    @Binding var content: String
    @Binding var stamp: LetterStamp
    let author: String
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let columns = size.isAccessibilitySize ? 1 : (size >= .xxLarge ? 2 : 4)
        VStack(alignment:.leading,spacing:14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                ForEach(LetterStamp.allCases) { value in stampButton(value) }
            }
            .sensoryFeedback(.selection,trigger:stamp)
            VStack(alignment:.leading,spacing:12) {
                TextField("收信人", text: $title,
                          prompt: Text("写给谁（选填）").foregroundColor(UniColor.tertiary), axis: .vertical)
                    .font(.system(.title3,design:.serif,weight:.semibold))
                    .lineLimit(1...3)
                UniColor.mist.frame(height:1)
                ZStack(alignment:.topLeading) {
                    if content.isEmpty {
                        Text(stamp.prompt).foregroundStyle(UniColor.tertiary)
                            .padding(.vertical,8).padding(.horizontal,5).allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    TextEditor(text:$content).frame(minHeight:160).scrollContentBackground(.hidden)
                        .accessibilityLabel("信件正文").accessibilityHint(stamp.prompt)
                        .accessibilityIdentifier("compose.letter.body")
                }.lineSpacing(5)
                HStack(alignment:.firstTextBaseline,spacing:10) {
                    Label(author,systemImage:"pencil").font(.footnote.weight(.medium)).lineLimit(2)
                    Spacer(minLength:0)
                    Text("\(content.utf16.count) / 5000").font(.caption).monospacedDigit()
                        .foregroundStyle(content.utf16.count > 5000 ? UniColor.danger : UniColor.tertiary)
                }
                .foregroundStyle(UniColor.secondary)
            }
            .padding(15)
            .background(UniColor.surface,in:RoundedRectangle(cornerRadius:15,style:.continuous))
            .overlay {
                RoundedRectangle(cornerRadius:15,style:.continuous).strokeBorder(UniColor.mist,lineWidth:1)
                    .allowsHitTesting(false)
            }
            Label("署名公开，先审后发。用称呼代替姓名，避免写出具体行踪、电话或寝室号。",systemImage:"lock")
                .font(.footnote).foregroundStyle(UniColor.secondary)
                .fixedSize(horizontal:false,vertical:true)
        }
        .tint(UniColor.link)
    }

    private func stampButton(_ value:LetterStamp) -> some View {
        let selected = value == stamp
        return Button { stamp = value } label: {
            VStack(spacing:6) {
                Image(systemName:value.letterSymbol + (selected ? ".fill" : ""))
                    .font(.body.weight(.medium)).accessibilityHidden(true)
                Text(value.rawValue).font(.footnote.weight(selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? UniColor.link : UniColor.secondary)
            .frame(maxWidth:.infinity,minHeight:54)
            .padding(.vertical,4)
            .background(selected ? UniColor.link.opacity(0.09) : .clear,
                        in:RoundedRectangle(cornerRadius:11,style:.continuous))
            .contentShape(Rectangle())
            .animation(reduced ? nil : UniMotion.feedback,value:selected)
        }
        .buttonStyle(TactileButton())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
