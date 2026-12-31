import SwiftUI
import UniPOCore
import UniPOUI

/// A received photo stays behind an explicit tap. The sender may see a small
/// thumbnail, decoded from an authorized response and only kept on this screen.
struct DirectFileCard: View {
    let message: MessageView
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var open = false
    @State private var thumb: UIImage?
    @State private var withdrawn = false
    @State private var request = UUID()

    var body: some View {
        Group {
            if let item = message.attachment {
                if withdrawn || !item.available {
                    Label(withdrawn ? "附件已收回" : item.title,systemImage:"arrow.uturn.backward")
                        .font(.footnote).foregroundStyle(.secondary).padding(.vertical,6)
                } else {
                    Button { open = true } label: {
                        if let thumb, phase == .active, item.image, message.senderId == auth.profile?.id {
                            Image(uiImage:thumb).resizable().scaledToFill()
                                .frame(width:182,height:140).clipped()
                                .overlay(alignment:.bottomTrailing) {
                                    Text(RoomDocumentCard.size(item.sizeBytes ?? 0))
                                        .font(.caption2).foregroundStyle(.white).padding(.horizontal,8).padding(.vertical,4)
                                        .background(Color.black.opacity(0.58),in:Capsule()).padding(8)
                                }.clipShape(RoundedRectangle(cornerRadius:17,style:.continuous))
                        } else { file(item) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.image ? "查看私信照片" : "查看私信文件，" + item.title)
                }
            }
        }
        .coversChat(open)
        .fullScreenCover(isPresented:$open) {
            SchoolSheet { RoomFileViewer(direct:message.conversationId,message:message.id) }.environment(auth)
        }
        .task(id:request) { await makePreview() }
        .onChange(of:message.attachment) { _,next in
            if next?.removed == true { withdraw() }
        }
        .onChange(of:auth.authenticationRevision) { _,_ in withdraw(); open = false }
        .onChange(of:phase) { _,state in
            if state == .background { thumb = nil; open = false; request = UUID() }
            if state == .active { request = UUID() }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusFileWithdrawn)) { note in
            if let event = note.object as? FileWithdrawal,
               event.conversation == message.conversationId, event.message == message.id { withdraw() }
        }
        .onReceive(NotificationCenter.default.publisher(for:.campusDirectReconnected)) { _ in
            if !withdrawn && thumb != nil { thumb = nil; request = UUID() }
        }
        .onDisappear { thumb = nil }
    }

    private func file(_ item:DirectFile) -> some View {
        HStack(spacing:11) {
            let pdf = item.contentType == "application/pdf"
            Image(systemName:item.image ? "photo.fill" : pdf ? "doc.richtext.fill" : "doc.text.fill")
                .font(.title2).foregroundStyle(UniColor.link)
                .frame(width:42,height:44)
            VStack(alignment:.leading,spacing:4) {
                Text(item.image ? "查看照片" : item.title).font(.body.weight(.medium))
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text((item.image ? "私信图片" : "私信文件") + " · " + RoomDocumentCard.size(item.sizeBytes ?? 0))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(13).frame(maxWidth:268,alignment:.leading)
        .background(UniColor.paper,in:RoundedRectangle(cornerRadius:16,style:.continuous))
    }

    private func withdraw() {
        withdrawn = true
        open = false
        thumb = nil
        request = UUID()
    }

    private func makePreview() async {
        guard !withdrawn, phase == .active, let item = message.attachment, item.available, item.image,
              message.senderId == auth.profile?.id else { return }
        let revision = auth.authenticationRevision, key = request
        do {
            let data = try await APIClient.shared.directFileBytes(message)
            let small = try await Task.detached(priority:.utility) { try ToolImaging.decode(data,limit:546) }.value
            guard !Task.isCancelled, phase == .active, !withdrawn, revision == auth.authenticationRevision, key == request else { return }
            thumb = small
        } catch { if key == request { thumb = nil } }
    }
}
