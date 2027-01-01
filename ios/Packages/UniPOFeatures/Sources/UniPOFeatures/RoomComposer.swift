import SwiftUI
import UniPOCore
import UniPOUI

struct RoomComposer: View {
    let draft: RoomWriting
    let receipt: Int
    let open: (Int64) -> Void
    let createPoll: () -> Void
    let send: () -> Void
    @State private var typing = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing:0) {
            if !draft.missingParts.isEmpty {
                HStack(spacing:8) {
                    Text("请补选" + draft.missingParts.joined(separator:"、") + "，或确认当前内容。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    Button("确认内容") { draft.acknowledgeRestoration() }
                        .font(.subheadline.weight(.medium)).fixedSize().frame(minHeight:44)
                }.padding(.horizontal,16)
            }
            if let note = draft.problem {
                ChatEntryNote(note:note) { draft.clearProblem() }
            }
            if let item = draft.quote {
                selection(item)
                    .transition(reduced ? .identity : .incomingDraft)
            }
            ChatEntry(text:Binding(get:{ draft.text },set:{ draft.edit($0) }), file:draft.file,
                      focus:$typing, sending:draft.sending, valid:draft.valid, receipt:receipt, limit:1800,
                      menuTitle:"照片、文件与投票", attach:draft.attach, send:send,
                      mention: RoomMentionText(draft.mention), removeMention: { draft.notify(nil) }) {
                UniMenuOption("发起投票或约时间",systemImage:"chart.bar") { typing = false; createPoll() }
            }
        }
        .padding(.vertical,7)
        .background(UniColor.surface)
        .overlay(alignment:.top) {
            Rectangle().fill(UniColor.ink.opacity(0.055)).frame(height:0.5).allowsHitTesting(false)
        }
        .animation(reduced ? nil : UniMotion.transition,value:draft.quote?.id)
        .onChange(of:draft.quote?.id) { _,next in if next != nil { typing = true } }
        .onChange(of:draft.mentionFocus) { _,_ in typing = true }
        .sensoryFeedback(.selection, trigger: draft.mentionFocus)
    }

    private func selection(_ item: RoomLine) -> some View {
        HStack(spacing:8) {
            Button { open(item.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName:"arrowshape.turn.up.left").foregroundStyle(UniColor.link)
                    Text(verbatim: item.author.name + " · " + item.preview)
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("回到原消息")
            Spacer(minLength:0)
            UniBarButton(.clear, title: "取消引用") { draft.reply(to:nil) }
                .disabled(draft.sending)
                .buttonStyle(TactileButton()).foregroundStyle(UniColor.secondary)
        }.padding(.leading,18).padding(.trailing,8)
    }
}
