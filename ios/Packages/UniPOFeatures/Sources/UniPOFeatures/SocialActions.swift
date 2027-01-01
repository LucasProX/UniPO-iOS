import SwiftUI
import UIKit
import PhotosUI
import UniPOCore
import UniPOUI

extension Notification.Name {
    /// object 为被删除帖子的 ID（Int64）；信息流和主页据此移除，不必整页刷新。
    static let unipoPostDeleted = Notification.Name("unipo.post.deleted")
    /// 本人发布成功；首页回到顶部刷新，让作者马上看到自己的 PO。
    static let unipoPostPublished = Notification.Name("unipo.post.published")
    /// object 为编辑后的帖子（PostView）；信息流就地替换（F13）。
    static let unipoPostUpdated = Notification.Name("unipo.post.updated")
}

/// 举报的对象：用户、帖子或评论。
enum ReportTarget: Identifiable, Hashable {
    case user(uid: String, name: String)
    case post(id: Int64)
    case comment(id: Int64)

    var id: String {
        switch self {
        case .user(let uid, _): return "user-\(uid)"
        case .post(let id): return "post-\(id)"
        case .comment(let id): return "comment-\(id)"
        }
    }

    var reasonHeader: String {
        switch self {
        case .user(_, let name): return "举报 \(name) 的原因"
        case .post: return "举报这条 PO 的原因"
        case .comment: return "举报这条评论的原因"
        }
    }
}

/// The picker is local. Evidence only leaves the device after an explicit submission.
struct ReportSheet: View {
    private struct Picture: Identifiable {
        let id = UUID()
        let data: Data
        var remote: Int64?
    }

    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let target: ReportTarget
    @State private var category: ReportCategory?
    @State private var detail = ""
    @State private var isSending = false
    @State private var picking = false
    @State private var errorMessage: String?
    @State private var submitted = false
    @State private var opening: CampusEditorSession?
    @State private var selection = [PhotosPickerItem]()
    @State private var pictures = [Picture]()

    init(target: ReportTarget) { self.target = target }
    init(uid: String, name: String) { self.target = .user(uid: uid, name: name) }

    var body: some View {
        NavigationStack {
            Group {
                if submitted { receipt } else { form }
            }
            .background(UniColor.paper.ignoresSafeArea())
            .navigationTitle("举报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !submitted {
                    UniTopItem(placement:.topBarLeading) { Button("取消") { dismiss() }.disabled(isSending) }
                    UniTopItem(placement:.topBarTrailing) {
                        if isSending { UniBusy() } else {
                            Button("提交") { Task { await submit() } }
                                .fontWeight(.semibold)
                                .disabled(category == nil || detail.utf16.count > 500 || opening == nil || picking)
                                .accessibilityIdentifier("report.submit")
                        }
                    }
                }
            }
        }
        .onAppear {
            if opening == nil { opening = CampusEditorSession(auth) }
            if opening == nil { dismiss() }
        }
        .onChange(of:auth.authenticationRevision) { _,_ in clear(); dismiss() }
        .onChange(of:auth.profile?.schoolId) { _,_ in clear(); dismiss() }
        .onChange(of:selection) { _,items in
            guard !items.isEmpty, !picking, !isSending else { return }
            picking = true
            Task { await prepare(items) }
        }
    }

    private var receipt: some View {
        VStack(spacing:15) {
            UniInsetIcon("checkmark.shield.fill",accent:.aqua,size:62)
            Text("举报已提交").font(.title3.bold()).foregroundStyle(UniColor.ink)
            Text("你可以在「我的举报」查看结果。重复提交同一内容只保留第一次的举报记录。")
                .font(.subheadline).foregroundStyle(UniColor.secondary).multilineTextAlignment(.center)
            Button("完成") { dismiss() }.buttonStyle(UniPrimaryButtonStyle()).padding(.top,8)
        }
        .padding(.horizontal,36).frame(maxWidth:560,maxHeight:.infinity)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text(target.reasonHeader).font(.title3.bold())
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:9),count:type.isAccessibilitySize ? 1 : 2),spacing:9) {
                    ForEach(ReportCategory.allCases) { item in categoryChoice(item) }
                }
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text("补充说明").font(.headline)
                        Spacer()
                        Text("\(detail.utf16.count) / 500").font(.caption.monospacedDigit())
                            .foregroundStyle(detail.utf16.count > 500 ? UniColor.danger : UniColor.secondary)
                    }
                    TextField("选填，可以写下具体经过", text:$detail, axis:.vertical)
                        .lineLimit(3...7).font(.body).padding(13).uniInsetCard(.neutral,radius:18)
                        .accessibilityIdentifier("report.detail")
                }
                evidence
                if let errorMessage { Text(errorMessage).font(.footnote).foregroundStyle(UniColor.danger) }
                Label("举报记录不展示你的账号。请先遮住截图中的姓名、学号和联系方式。", systemImage:"lock.shield")
                    .font(.footnote).foregroundStyle(UniColor.secondary).fixedSize(horizontal:false,vertical:true)
            }
            .foregroundStyle(UniColor.ink).padding(.horizontal,18).padding(.vertical,20)
            .frame(maxWidth:640).frame(maxWidth:.infinity).disabled(isSending)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func categoryChoice(_ item:ReportCategory) -> some View {
        let selected = category == item
        return Button { category = item } label: {
            HStack(spacing:5) {
                Text(item.title).font(.subheadline.weight(selected ? .semibold : .regular))
                    .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:1)
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .font(.footnote).foregroundStyle(selected ? UniColor.ink : UniColor.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(UniColor.ink).padding(.horizontal,11).padding(.vertical,8).frame(minHeight:47)
            .background(UniColor.ink.opacity(selected ? 0.08 : 0.035),in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(selected ? UniColor.ink : .clear,lineWidth:1.3))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileButton(scale:0.98))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("report.category." + item.rawValue)
    }

    private var evidence: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("证据图片").font(.headline)
                Spacer()
                Text("\(pictures.count) / 3").font(.caption.monospacedDigit()).foregroundStyle(UniColor.secondary)
            }
            HStack(spacing:12) {
                ForEach(pictures) { item in
                    if let image = UIImage(data:item.data) {
                        Image(uiImage:image).resizable().scaledToFill().frame(width:74,height:74)
                            .clipShape(RoundedRectangle(cornerRadius:16))
                            .overlay(alignment:.topTrailing) {
                                Button { pictures.removeAll { $0.id == item.id } } label: {
                                    Image(systemName:"xmark.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.white,.black.opacity(0.75)).frame(width:44,height:44)
                                }.buttonStyle(.plain).accessibilityLabel("移除证据图")
                                    .offset(x:9,y:-9).disabled(picking)
                            }.privacySensitive()
                    }
                }
                if pictures.count < 3 {
                    PhotosPicker(selection:$selection,maxSelectionCount:3-pictures.count,matching:.images) {
                        ZStack {
                            RoundedRectangle(cornerRadius:16).fill(UniColor.ink.opacity(0.05))
                            if picking { UniBusy() }
                            else { Image(systemName:"photo.badge.plus").font(.title3) }
                        }.frame(width:74,height:74)
                    }.buttonStyle(TactileButton()).disabled(picking)
                        .accessibilityLabel("添加证据图").accessibilityIdentifier("report.evidence.add")
                }
            }
            Text("选填，提交时上传，最多三张。").font(.footnote).foregroundStyle(UniColor.secondary)
        }
    }

    private func clear() {
        opening = nil
        selection = []
        pictures = []
        detail = ""
    }

    private func prepare(_ items:[PhotosPickerItem]) async {
        defer { picking = false; selection = [] }
        guard let ticket = opening, ticket.isActive(opening,in:auth) else { return }
        errorMessage = nil
        for item in items.prefix(3-pictures.count) {
            do {
                guard let data = try await item.loadTransferable(type:Data.self) else { throw URLError(.cannotDecodeContentData) }
                let jpeg = try await Task.detached(priority:.userInitiated) { try CampusJPEG.encode(data) }.value
                guard ticket.isActive(opening,in:auth) else { return }
                guard jpeg.count <= 5*1024*1024 else { throw URLError(.dataLengthExceedsMaximum) }
                if !pictures.contains(where: { $0.data == jpeg }) { pictures.append(Picture(data:jpeg)) }
            } catch {
                guard ticket.isActive(opening,in:auth) else { return }
                errorMessage = "有图片无法读取或超过 5 MB，请重新选择。"
            }
        }
    }

    private func submit() async {
        guard !submitted, !isSending, !picking, let category, detail.utf16.count <= 500,
              let ticket = opening, ticket.isActive(opening,in:auth) else { return }
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            let note = detail.trimmingCharacters(in:.whitespacesAndNewlines)
            var ids = [Int64]()
            for item in pictures {
                if let id = item.remote { ids.append(id); continue }
                let uploaded = try await APIClient.shared.uploadImage(data:item.data,filename:"evidence.jpg",
                    purpose:"report_evidence",expectedRevision:ticket.revision)
                guard ticket.isActive(opening,in:auth), let i = pictures.firstIndex(where: { $0.id == item.id }),
                      uploaded.id > 0, uploaded.contentType == "image/jpeg" else { throw CancellationError() }
                pictures[i].remote = uploaded.id
                ids.append(uploaded.id)
            }
            guard ticket.isActive(opening,in:auth) else { return }
            switch target {
            case .user(let uid,_):
                _ = try await APIClient.shared.reportUser(uid:uid,category:category,detail:note,evidenceIds:ids,
                    expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            case .post(let id):
                _ = try await APIClient.shared.reportPost(id:id,category:category,detail:note,evidenceIds:ids,
                    expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            case .comment(let id):
                _ = try await APIClient.shared.reportComment(id:id,category:category,detail:note,evidenceIds:ids,
                    expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            }
            guard ticket.isActive(opening,in:auth) else { return }
            submitted = true
            clear()
        } catch {
            guard ticket.isActive(opening,in:auth) else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "提交失败，请重试"
        }
    }
}

/// 系统分享面板；只有用户真的完成分享才回调，用于记分享次数。
@MainActor
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onComplete: () -> Void
    @Environment(AuthStore.self) private var auth

    @MainActor final class Coordinator {
        private var completion: (() -> Void)?
        init(_ completion: @escaping () -> Void) { self.completion = completion }
        func finish(_ succeeded: Bool) {
            let callback = completion
            completion = nil
            if succeeded { callback?() }
        }
    }

    func makeCoordinator() -> Coordinator {
        let revision = auth.authenticationRevision
        let school = auth.profile?.schoolId
        let account = auth.profile?.id
        return Coordinator { [auth, onComplete] in
            guard revision == auth.authenticationRevision, account == auth.profile?.id,
                  school == auth.profile?.schoolId, !auth.isSessionRecoveryPending else { return }
            onComplete()
        }
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        // SwiftUI's presenting sheet owns the device's presentation geometry.
        // Do not present again on a global key window or attach a stale anchor.
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let coordinator = context.coordinator
        controller.completionWithItemsHandler = { _, completed, _, error in
            let succeeded = completed && error == nil
            Task { @MainActor in coordinator.finish(succeeded) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    let id = UUID()
    let text: String
}
