import SwiftUI
import UniPOCore
import UniPOUI

struct WallComposer: View {
    @Binding var input: WallInput
    private var meeting: Bool { input.kind == "BUDDY" }
    private var accent: Color { meeting ? ExchangeColor.green : UniColor.gold }
    private var field: String {
        switch input.kind {
        case "LOST": return "遗失时间"
        case "FOUND": return "拾到时间"
        default: return "集合时间"
        }
    }
    var body: some View {
        if input.kind == "QUESTION" {
            Label("解决后，你可以采纳一位同学的回答。", systemImage: "bubble.left.and.exclamationmark.bubble.right")
                .font(.footnote).foregroundStyle(UniColor.blue)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if meeting {
                    UniCounter("想再约 \(input.capacity) 位同学", value: $input.capacity, in: 1...20)
                } else {
                    UniChoiceBar("寻物或招领", selection: $input.kind, [("LOST","我丢了"),("FOUND","我捡到")])
                }
                StripPicker(labels: meeting ? WallInput.meetups : WallInput.items,
                            selected: input.category, tint: accent, inset: 0) { input.category = $0 }
                UniDateField(field, selection: $input.moment, displayedComponents: [.date, .hourAndMinute])
                    .environment(\.timeZone, ActivityTime.zone).font(.subheadline)
                Divider()
                HStack {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(accent)
                    TextField(meeting ? "集合地点，如图书馆北门" : "大致地点，如三教一楼", text: $input.place)
                        .textInputAutocapitalization(.never).submitLabel(.done)
                }.font(.subheadline).frame(minHeight: 36)
                Text(meeting ? "仅你能查看名单。有人加入后，时间、地点和正文将锁定。"
                     : "审核后公开。保留一处特征，等对方私信核对。请遮挡照片中的证件信息和面孔。")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).background(accent.opacity(0.068), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

extension WallInput {
    static func prompt(_ tag: String?) -> String {
        switch tag {
        case "求助": return "遇到了什么问题？已经试过哪些方法？"
        case "找搭子": return "想一起做什么？要准备什么，第一次来也可以吗？"
        case "失物招领": return "写一写物品外观和经过…"
        case "表白墙": return "留下一份感谢或心意…"
        default: return "分享你的校园生活…"
        }
    }
}
