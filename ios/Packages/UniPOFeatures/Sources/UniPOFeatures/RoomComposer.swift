import SwiftUI
import UniPOCore
import UniPOUI

struct RoomComposer: View {
    let draft: RoomWriting
    let receipt: Int
    let chooseStudent: () -> Void
    let createPoll: () -> Void
    let send: () -> Void
    @FocusState private var typing: Bool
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
                selection("arrowshape.turn.up.left",item.author.name + " · " + item.preview) { draft.reply(to:nil) }
                    .transition(reduced ? .identity : .incomingDraft)
            }
            if let item = draft.mention {
                selection("at",item.name) { draft.notify(nil) }
                    .transition(reduced ? .identity : .incomingDraft)
            }
            ChatEntry(text:Binding(get:{ draft.text },set:{ draft.edit($0) }), file:draft.file,
                      focus:$typing, sending:draft.sending, valid:draft.valid, receipt:receipt, limit:1800,
                      menuTitle:"照片、文件、投票与提醒", attach:draft.attach, send:send,
                      promptMention:draft.mention == nil ? chooseStudent : nil) {
                UniMenuOption("发起投票或约时间",systemImage:"chart.bar") { typing = false; createPoll() }
                UniMenuOption("提醒群成员",systemImage:"at") { chooseStudent() }
            }
        }
        .padding(.vertical,7)
        .background(UniColor.surface)
        .overlay(alignment:.top) {
            Rectangle().fill(UniColor.ink.opacity(0.055)).frame(height:0.5).allowsHitTesting(false)
        }
        .disabled(draft.sending)
        .animation(reduced ? nil : UniMotion.transition,value:draft.quote?.id)
        .animation(reduced ? nil : UniMotion.transition,value:draft.mention?.id)
        .onChange(of:draft.quote?.id) { _,next in if next != nil { typing = true } }
        .onChange(of:draft.mention?.id) { _,next in if next != nil { typing = true } }
    }

    private func selection(_ icon: String, _ label: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing:8) {
            Image(systemName:icon).foregroundStyle(UniColor.link)
            Text(label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength:0)
            UniBarButton(.clear, title: "移除", action: remove)
                .buttonStyle(TactileButton()).foregroundStyle(UniColor.secondary)
        }.padding(.leading,18).padding(.trailing,8)
    }
}
