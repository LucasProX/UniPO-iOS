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

struct MailLandscape: View {
    var inDirectory = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing:13) {
            Image(systemName:inDirectory ? "envelope.open" : "square.and.pencil")
                .font(.title3.weight(.medium)).foregroundStyle(UniColor.link)
                .frame(width:40,height:40)
                .background(UniColor.link.opacity(0.09),in:RoundedRectangle(cornerRadius:12,style:.continuous))
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                Text(inDirectory ? "表白墙" : "写一封信")
                    .font(.headline).foregroundStyle(UniColor.ink)
                Text(inDirectory ? "校园来信" : "公开署名，审核后刊登")
                    .font(.footnote).foregroundStyle(UniColor.secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
            if !size.isAccessibilitySize {
                Image(systemName:"chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(UniColor.tertiary).accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(.vertical,12).contentShape(Rectangle())
    }
}

struct MailHeading: View {
    let post: PostView
    var expanded = false

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline,spacing:9) {
                Label(post.stamp.rawValue,systemImage:post.stamp.letterSymbol)
                    .foregroundStyle(UniColor.link)
                Text(RelativeTime.text(from:post.publishedAt ?? post.createdAt))
                    .foregroundStyle(UniColor.tertiary)
            }
            .font(.caption.weight(.medium))
            Text(post.letterHeading)
                .font(.system(expanded ? .title3 : .headline,design:.serif,weight:.semibold))
                .foregroundStyle(UniColor.ink).lineLimit(expanded ? nil : 2)
                .fixedSize(horizontal:false,vertical:true)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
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
        VStack(alignment:.leading,spacing:14) {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:size.isAccessibilitySize ? 130 : 67),spacing:6)],spacing:6) {
                ForEach(LetterStamp.allCases) { value in stampButton(value) }
            }
            .sensoryFeedback(.selection,trigger:stamp)
            VStack(alignment:.leading,spacing:12) {
                TextField("写给谁（选填）",text:$title,axis:.vertical)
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
