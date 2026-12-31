import SwiftUI
import UniPOCore
import UniPOUI

extension WallCard {
    var accent: Color {
        if !active { return state == "SOLVED" ? ExchangeColor.green : UniColor.secondary }
        switch kind {
        case "BUDDY": return ExchangeColor.green
        case "FOUND": return ExchangeColor.purple
        case "LOST": return UniColor.gold
        default: return UniColor.blue
        }
    }
}

struct WallPostSummary: View {
    let wall: WallCard
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: wall.kind == "BUDDY" ? "calendar" : "mappin.and.ellipse")
                .foregroundStyle(wall.accent)
            Text([wall.kind == "BUDDY" ? wall.timestamp : wall.category ?? "", wall.place ?? ""].joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            Text(wall.label()).font(.caption.bold()).foregroundStyle(wall.accent)
        }.padding(.top, 3)
    }
}

struct AnswerStatus: View {
    let wall: WallCard
    let mine: Bool
    let accepted: String?
    let busy: Bool
    let go: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(accepted.map { "已采纳 · \($0)的回答" } ?? wall.label(),
                      systemImage: wall.active ? "questionmark.circle" : "checkmark.circle.fill")
                    .lineLimit(2).font(.subheadline.weight(.semibold)).foregroundStyle(wall.accent)
                Spacer(minLength: 6)
                if mine {
                    Button(wall.active ? "标记解决" : "重新开放") { go(wall.active ? "SOLVE" : "REOPEN") }
                        .disabled(busy)
                } else if wall.active { Button("写回答") { go("WRITE") } }
            }.font(.subheadline.weight(.medium))
            if mine && wall.active {
                Text("可从评论中采纳一条有用的回答，或直接标记解决。").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(14).background(wall.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
    }
}

struct LostItemStatus: View {
    let wall: WallCard
    let mine: Bool
    let busy: Bool
    let go: (String) -> Void
    @State private var match = false
    private var lost: Bool { wall.kind == "LOST" }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label((lost ? "寻物 · " : "招领 · ") + (wall.category ?? ""),
                      systemImage: lost ? "magnifyingglass" : "shippingbox")
                    .font(.subheadline.bold())
                Spacer()
                Text(wall.label()).font(.footnote.weight(.medium))
            }.foregroundStyle(wall.accent)
            Divider()
            Label(wall.place ?? "", systemImage: "mappin.and.ellipse").font(.subheadline.weight(.medium))
            Label(wall.timestamp + " 左右", systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
            if wall.active {
                Text("请私信核对独有特征，约在保卫处或值班室交接。勿转账或发送证件照。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if mine || wall.active {
                HStack {
                    if mine {
                        Button(wall.active ? (lost ? "标记找回" : "标记归还") : "重新开放") {
                            go(wall.active ? "SOLVE" : "REOPEN")
                        }.disabled(busy).buttonStyle(UniAction(primary:true))
                        if wall.active {
                            Button("结束") { go("CLOSE") }.buttonStyle(UniAction()).disabled(busy)
                        }
                    } else {
                        Button(lost ? "提供线索" : "私信认领") { go("CHAT") }.buttonStyle(UniAction(primary:true))
                    }
                }.font(.subheadline.bold()).buttonBorderShape(.capsule).tint(wall.accent)
            }
            if wall.active {
                Button { match = true } label: {
                    Label(lost ? "看看同类招领" : "看看同类寻物", systemImage: "rectangle.on.rectangle")
                        .font(.footnote.bold())
                }
            }
        }.padding(16)
        .background(wall.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
        .fullScreenCover(isPresented: $match) {
            SchoolSheet { CampusGate { HelpDesk(kind: lost ? "FOUND" : "LOST", category: wall.category ?? "") } }
        }
    }
}

struct WallChoice: Identifiable {
    let id = UUID()
    let action: String
    let version: Int
    var comment: Int64?
    var label: String {
        switch action {
        case "REOPEN": return "重新开放这条互助？"
        case "CLOSE": return "结束这条互助？"
        case "ACCEPT": return "采纳这条回答？"
        default: return "确认问题已经解决？"
        }
    }
    var message: String {
        switch action {
        case "REOPEN": return "原有评论会保留，之前的采纳标记将取消。"
        case "ACCEPT": return "这条回答会置顶，回答者也会收到通知。"
        default: return "这条内容将移出进行中的互助，可以从我的发布中重新开放。"
        }
    }
}
