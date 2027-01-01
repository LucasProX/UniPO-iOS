import SwiftUI
import PhotosUI
import UIKit
import UniPOCore
import UniPOUI

struct ChannelEditor: View {
    @State private var original: CampusCircle?
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var name: String
    @State private var category: String
    @State private var introduction: String
    @State private var announcement: String
    @State private var restricted: Bool
    @State private var issue: String?
    @State private var saving = false
    @State private var created: CampusCircle?
    @State private var viewer = ""
    @State private var page: CampusEditorSession?
    @State private var chosen: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var jpeg: Data?
    @State private var uploaded: Int64?
    @State private var removeCover = false
    @State private var preparing = false
    @State private var confirm = false
    @State private var request = UUID()
    @State private var photoRequest = UUID()
    @State private var crop:CropImage?
    @State private var approved = false
    @State private var checking = false
    @State private var checkRequest = UUID()
    @State private var accessIssue:String?
    @State private var receipt:String?
    @State private var finished:CampusCircle?
    @State private var discard = false
    @State private var replace = false
    @State private var nextVersion:CampusCircle?

    init(group: CampusCircle? = nil) {
        _original = State(initialValue:group)
        _name = State(initialValue: group?.name ?? "")
        _category = State(initialValue: group?.category ?? "")
        _introduction = State(initialValue: group?.description ?? "")
        _announcement = State(initialValue: group?.announcement ?? "")
        _restricted = State(initialValue: group?.uploadManagersOnly == true)
    }

    private var valid: Bool {
        editable && !preparing && !checking && nextVersion == nil && finished == nil &&
        (1...40).contains(name.channelText.utf16.count) && (1...600).contains(introduction.channelText.utf16.count)
        && announcement.utf16.count <= 1000 && category.utf16.count <= 24
    }

    private var editable:Bool {
        page?.isActive(page,in:auth) == true && viewer == auth.circleAccessScope && auth.isAuthenticated && !auth.resolvingCircleAccess &&
            auth.profile?.schoolId != nil && phase != .background &&
            (original == nil || (approved && original?.mine == true && original?.joined == true && original?.owner.id == auth.profile?.id))
    }

    private var dirty:Bool {
        name != (original?.name ?? "") || category != (original?.category ?? "") ||
            introduction != (original?.description ?? "") || announcement != (original?.announcement ?? "") ||
            restricted != (original?.uploadManagersOnly == true) || jpeg != nil || removeCover
    }

    private var confirmExit: Bool { created == nil && (dirty || saving) }

    var body: some View {
        Group {
            if let created, viewer == auth.circleAccessScope { ChannelSpace(id: created.id) }
            else if editable { form }
            else if let accessIssue,phase != .background {
                UniErrorState(accessIssue) { Task { await check() } }
            } else { UniBusy() }
        }
        .managesSchoolClose(confirmExit)
        .interactiveDismissDisabled(confirmExit)
        .uniBackProtected(confirmExit)
        .toolbar {
            if confirmExit {
                UniTopItem(placement:.cancellationAction) {
                    Button("取消") { discard = true }.disabled(saving)
                        .accessibilityIdentifier("circle.edit.cancel")
                }
            }
        }
        .uniConfirmationDialog("放弃本次修改？",isPresented:$discard,titleVisibility:.visible) {
            Button("放弃修改",role:.destructive) { dismiss() }
            Button("继续编辑",role:.cancel) {}
        }
        .task(id:phase == .background) {
            if viewer.isEmpty {
                viewer = auth.circleAccessScope
                page = CampusEditorSession(auth)
            }
            if phase != .background && created == nil && !approved { await check() }
        }
        .onChange(of:auth.circleAccessScope) { _,_ in
            page = nil
            request = UUID(); photoRequest = UUID(); checkRequest = UUID(); image = nil; jpeg = nil; uploaded = nil
            chosen = nil; confirm = false; created = nil; crop = nil
            dismiss()
        }
        .onChange(of:phase) { _,value in
            if value == .background && created == nil {
                photoRequest = UUID(); preparing = false; chosen = nil; confirm = false; crop = nil
                checkRequest = UUID(); checking = false
                approved = false; nextVersion = nil; replace = false; discard = false; accessIssue = nil
            }
        }
        .uniAlert("封面尚未确认",isPresented:Binding(get:{ receipt != nil },set:{ if !$0 { receipt = nil } })) {
            Button("知道了") { finish() }
        } message: { Text(receipt ?? "") }
    }

    private var form: some View {
        UniEditor {
            if nextVersion != nil {
                Section {
                    Text("其他设备更新了圈子资料。保留了本次输入，核对后可载入最新资料。")
                        .font(.subheadline)
                    Button("载入最新资料") { replace = true }
                }
            }
            coverSection
            Section {
                TextField("圈子名称", text: $name).font(.headline)
                TextField("兴趣标签（选填）", text: $category)
                if category.utf16.count > 24 {
                    Text("兴趣标签最多 24 个字").font(.caption).foregroundStyle(UniColor.danger)
                }
                TextField("介绍你们会一起做的事", text: $introduction, axis: .vertical).lineLimit(3...8)
            } header: { Text("本校可见") }
            footer: { Text("名称不超过 40 字，在本校内唯一。简介 \(introduction.utf16.count)/600") }
            Section {
                TextField("集合时间、管理规则或文件说明", text: $announcement, axis: .vertical).lineLimit(4...10)
            } header: { Text("圈内公告") }
            footer: { Text("仅加入后可见  \(announcement.utf16.count)/1000") }
            Section {
                Toggle("仅管理人员可上传文件", isOn: $restricted)
            } footer: { Text("普通成员仍然可以阅读、收藏和引用已有的文件。") }
            Section {
                Button {
                    if jpeg != nil || removeCover { confirm = true }
                    else { Task { await save() } }
                } label: {
                    HStack {
                        Spacer()
                        if saving { UniBusy() }
                        Text(original == nil ? "创建并成为圈主" : "保存更改").fontWeight(.semibold)
                        Spacer()
                    }
                }.disabled(!valid || saving)
            }
        }
        .disabled(saving || finished != nil)
        .uniConfirmationDialog("载入最新资料会替换尚未保存的修改。",isPresented:$replace,titleVisibility:.visible) {
            Button("载入最新资料",role:.destructive) { loadLatest() }
            Button("保留输入",role:.cancel) {}
        }
        .fullScreenCover(item:$crop) { shown in
            BannerFraming(format:.circle,image:shown.image,cancel:{ crop = nil }) { data in
                guard crop?.id == shown.id, editable else { return }
                crop = nil
                guard let preview = UIImage(data:data) else { issue = "照片无法预览，请重新选择。"; return }
                jpeg = data; image = preview; uploaded = nil; removeCover = false
            }
        }
        .navigationTitle(original == nil ? "创建兴趣圈" : "编辑圈子").navigationBarTitleDisplayMode(.inline)
        .uniConfirmationDialog(removeCover ? "移除兴趣圈封面？" : "使用这张封面？",isPresented:$confirm,titleVisibility:.visible) {
            Button(removeCover ? "移除并保存" : original == nil ? "上传并创建" : "上传并保存",
                   role:removeCover ? .destructive : nil) { Task { await save() } }
            Button("继续编辑",role:.cancel) {}
        } message: {
            Text(removeCover ? "移除后将显示圈名首字。" : "封面将向能看到这个兴趣圈的同校同学展示。请确认照片已获授权。")
        }
        .channelAlert($issue)
    }

    private var coverSection:some View {
        Section {
            VStack(alignment:.leading,spacing:13) {
                if image != nil || (original?.coverPhoto != nil && !removeCover) {
                    preview(pixels:720)
                        .aspectRatio(CGFloat(CircleCover.aspect),contentMode:.fit)
                        .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                }
                HStack(spacing:13) {
                    preview(pixels:360)
                        .frame(width:54,height:54)
                        .clipShape(RoundedRectangle(cornerRadius:16,style:.continuous))
                    VStack(alignment:.leading,spacing:4) {
                        Text(name.channelText.isEmpty ? "兴趣圈名称" : name.channelText).font(.headline).lineLimit(2)
                        Text(removeCover ? "将改用圈名首字" : "目录预览").font(.footnote).foregroundStyle(UniColor.secondary)
                    }
                    Spacer(minLength:0)
                    if preparing { UniBusy().tint(UniColor.link).accessibilityLabel("读取照片") }
                }
            }.padding(.vertical,4)
            .animation(still ? nil : UniMotion.feedback,value:preparing)
            PhotosPicker(selection:$chosen,matching:.images) {
                Label(image != nil || (original?.coverPhoto != nil && !removeCover) ? "更换封面" : "从相册选择封面",
                      systemImage:"photo.on.rectangle")
            }
            .disabled(preparing)
            .onChange(of:chosen) { _,value in
                guard let value else { return }
                preparing = true
                let ticket = UUID()
                photoRequest = ticket
                Task { await prepare(value,ticket:ticket) }
            }
            if image != nil || removeCover {
                Button(original?.coverPhoto == nil ? "取消选图" : "恢复原封面") {
                    image = nil; jpeg = nil; uploaded = nil; removeCover = false; chosen = nil
                }.disabled(preparing)
            }
            if original?.cover != nil && !removeCover {
                Button("移除封面",role:.destructive) {
                    image = nil; jpeg = nil; uploaded = nil; removeCover = true; chosen = nil
                }.disabled(preparing)
            }
        } header: { Text("兴趣圈封面 · 选填") }
        footer: { Text("可拖动和缩放照片。列表使用中间的方形区域，确认后才会上传裁剪结果。") }
    }

    @ViewBuilder private func preview(pixels:Int) -> some View {
        if let image {
            Color.clear.overlay { Image(uiImage:image).resizable().scaledToFill() }.clipped()
        } else {
            ChannelCoverArt(target:removeCover ? nil : original?.coverPhoto,pixels:pixels) {
                ChannelInitial(name:name)
            }
        }
    }

    private func prepare(_ selected:PhotosPickerItem,ticket:UUID) async {
        defer { if photoRequest == ticket { preparing = false; chosen = nil } }
        do {
            guard let data = try await selected.loadTransferable(type:Data.self) else { throw ToolIssue("未能读取照片") }
            guard editable, ticket == photoRequest, !Task.isCancelled else { return }
            let result = try await Task.detached(priority:.userInitiated) { try BannerImaging.decode(data) }.value
            guard editable, ticket == photoRequest, !Task.isCancelled else { return }
            crop = CropImage(image:result)
        } catch {
            if ticket == photoRequest && editable && !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func check() async {
        guard let original, viewer == auth.circleAccessScope, phase != .background else { return }
        let ticket = UUID()
        checkRequest = ticket
        accessIssue = nil
        checking = true
        defer { if ticket == checkRequest { checking = false } }
        do {
            let latest = try await APIClient.shared.campusCircle(original.id)
            guard ticket == checkRequest, viewer == auth.circleAccessScope, phase != .background, !Task.isCancelled else { return }
            guard latest.id == original.id, latest.mine, latest.joined, latest.owner.id == auth.profile?.id else {
                throw ToolIssue("只有当前圈主可以编辑资料。")
            }
            nextVersion = latest.version == original.version ? nil : latest
            approved = true
        } catch {
            if ticket == checkRequest, viewer == auth.circleAccessScope, !Task.isCancelled, phase != .background {
                approved = false; accessIssue = error.localizedDescription
            }
        }
    }

    private func loadLatest() {
        guard let nextVersion, editable, nextVersion.mine, nextVersion.id == original?.id else { return }
        photoRequest = UUID(); preparing = false; chosen = nil; crop = nil
        original = nextVersion
        name = nextVersion.name; category = nextVersion.category
        introduction = nextVersion.description; announcement = nextVersion.announcement ?? ""
        restricted = nextVersion.uploadManagersOnly == true
        jpeg = nil; image = nil; uploaded = nil; removeCover = false
        self.nextVersion = nil
    }

    private func finish() {
        guard let finished, viewer == auth.circleAccessScope else { return }
        receipt = nil
        if original == nil { created = finished } else { dismiss() }
        NotificationCenter.default.post(name:.channelsChanged,object:nil)
    }

    private func save() async {
        guard !saving, valid, phase == .active, let editor = page else { return }
        saving = true
        defer { saving = false }
        let ticket = UUID()
        request = ticket
        do {
            if let original {
                let latest = try await APIClient.shared.campusCircle(original.id)
                guard ticket == request, editable, !Task.isCancelled else { return }
                guard latest.mine,latest.joined,latest.id == original.id,latest.owner.id == auth.profile?.id else {
                    approved = false
                    accessIssue = "只有当前圈主可以编辑资料。"
                    return
                }
                guard latest.version == original.version else { nextVersion = latest; return }
            }
            if let jpeg, uploaded == nil {
                let value = try await APIClient.shared.uploadCircleCover(jpeg,expectedRevision:editor.revision)
                guard ticket == request, editable, !Task.isCancelled else { return }
                uploaded = value
            }
            let result = try await APIClient.shared.saveCircle(original, name: name.channelText, category: category.channelText,
                        description: introduction.channelText, announcement: announcement.channelText, staffFiles: restricted,
                        coverMediaId:uploaded,clearCover:removeCover,
                        expectedSchoolId:editor.space.school,expectedRevision:editor.revision)
            guard ticket == request, viewer == auth.circleAccessScope, !Task.isCancelled else { return }
            guard result.mine, result.joined, result.id > 0, original == nil || original?.id == result.id else {
                throw ToolIssue("资料回执不完整，请返回核对兴趣圈。")
            }
            finished = result
            receipt = CircleCover.receipt(result,requested:uploaded,clear:removeCover)
            jpeg = nil; image = nil; uploaded = nil
            if receipt == nil { finish() }
        } catch { if ticket == request && editable && !Task.isCancelled { issue = error.localizedDescription } }
    }
}

struct SectionManager: View {
    let group: CampusCircle
    @State private var rooms: [ChannelSection] = []
    @State private var issue: String?
    @State private var edit: ChannelSection?
    @State private var new = false
    @State private var remove: ChannelSection?
    @State private var version = 0
    @Environment(AuthStore.self) private var auth

    var body: some View {
        UniEditor {
            Section {
                Label("综合", systemImage: "bubble.left.and.bubble.right")
            } footer: { Text("综合频道一直保留。移除其他频道后，原话题和回复会回到这里。") }
            Section {
                ForEach(rooms) { room in
                    Button { edit = room } label: {
                        HStack(spacing: 12) {
                            Image(systemName: room.announcementsOnly ? "megaphone.fill" : "bubble.left.and.bubble.right")
                                .foregroundStyle(group.accent).frame(width: 32)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(room.name).font(.headline)
                                Text(room.announcementsOnly ? "仅管理人员可发布 · 成员可回复" : "所有成员可发言")
                                    .font(.footnote).foregroundStyle(.secondary)
                                if !room.description.isEmpty { Text(room.description).font(.subheadline) }
                            }
                            Spacer()
                            Image(systemName: "pencil").foregroundStyle(.secondary)
                        }.padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain).swipeActions {
                        Button("移除", role: .destructive) { remove = room }
                    }.uniContextMenu {
                        Button("编辑", systemImage: "pencil") { edit = room }
                        Button("移除", systemImage: "trash", role: .destructive) { remove = room }
                    }
                }
                Button("新建频道", systemImage: "plus") { new = true }.disabled(rooms.count >= 18)
            } header: { Text("已有 \(rooms.count) 个 · 最多 18 个") }
        }
        .navigationTitle("频道管理").navigationBarTitleDisplayMode(.inline)
        .task(id: version) { await reload() }
        .refreshable { await reload() }
        .fullScreenCover(item: $edit, onDismiss: { version += 1 }) { room in
            SchoolSheet { ChannelSectionEditor(group: group, room: room) }.environment(auth)
        }
        .fullScreenCover(isPresented: $new, onDismiss: { version += 1 }) {
            SchoolSheet { ChannelSectionEditor(group: group, room: nil) }.environment(auth)
        }
        .uniConfirmationDialog("原话题将移至综合，仍能继续讨论。", isPresented: Binding(
            get: { remove != nil }, set: { if !$0 { remove = nil } }), titleVisibility: .visible, presenting: remove) { item in
            Button("移除「\(item.name)」", role: .destructive) { Task { await erase(item) } }
            Button("取消", role: .cancel) {}
        }
        .channelAlert($issue)
    }

    private func reload() async {
        let revision = auth.authenticationRevision
        do {
            let next = try await APIClient.shared.sections(group.id)
            if !Task.isCancelled && revision == auth.authenticationRevision { rooms = next }
        } catch { if !Task.isCancelled && revision == auth.authenticationRevision { issue = error.localizedDescription } }
    }

    private func erase(_ item: ChannelSection) async {
        let revision = auth.authenticationRevision
        do {
            try await APIClient.shared.deleteSection(item)
            guard revision == auth.authenticationRevision else { return }
            NotificationCenter.default.post(name: .channelsChanged, object: nil)
            version += 1
        } catch { issue = error.localizedDescription; version += 1 }
    }
}

private struct ChannelSectionEditor: View {
    let group: CampusCircle
    let room: ChannelSection?
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?
    @State private var title: String
    @State private var introduction: String
    @State private var restricted: Bool
    @State private var saving = false

    init(group: CampusCircle, room: ChannelSection?) {
        self.group = group
        self.room = room
        _title = State(initialValue: room?.name ?? "")
        _introduction = State(initialValue: room?.description ?? "")
        _restricted = State(initialValue: room?.announcementsOnly == true)
    }

    var body: some View {
        UniEditor {
            Section {
                TextField("频道名称，例如 每周选片", text: $title)
                TextField("适合讨论哪些内容", text: $introduction, axis: .vertical).lineLimit(3...8)
            } footer: { Text("名称不超过 24 字，简介 \(introduction.utf16.count)/160") }
            Section {
                Toggle("仅管理人员可发布", isOn: $restricted)
            } footer: { Text("开启后，只有圈主和协管可发布新话题，成员可以回复。") }
            Button("保存频道") { Task { await save() } }
                .disabled(saving || !(1...24).contains(title.channelText.utf16.count) || introduction.utf16.count > 160)
        }.navigationTitle(room == nil ? "新建频道" : "编辑频道")
            .navigationBarTitleDisplayMode(.inline).channelAlert($issue)
    }

    private func save() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        let revision = auth.authenticationRevision
        do {
            _ = try await APIClient.shared.saveSection(group.id, section: room, name: title.channelText,
                                                        description: introduction.channelText, restricted: restricted)
            if revision == auth.authenticationRevision {
                NotificationCenter.default.post(name: .channelsChanged, object: nil)
                dismiss()
            }
        } catch { if revision == auth.authenticationRevision { issue = error.localizedDescription } }
    }
}
