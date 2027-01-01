import SwiftUI
import UniPOCore
import UniPOUI

struct CampusRoomEditor: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    private let current: RoomDetail?
    @State private var original: CampusRoom?
    let didSave: (CampusRoom) -> Void
    @State private var title: String
    @State private var about: String
    @State private var theme: RoomTheme
    @State private var listed: Bool
    @State private var muted: Bool
    @State private var key = UUID().uuidString
    @State private var issue: String?
    @State private var saving = false
    @State private var picking = false
    @State private var portrait: UIImage?
    @State private var mediaID: Int64?
    @State private var clearAvatar = false
    private var custom: Bool { portrait != nil || (original?.avatarUrl != nil && !clearAvatar) }
    @State private var confirming = false
    private var viewer: TeamViewer { TeamViewer(auth) }
    @State private var page: CampusEditorSession?

    init(detail: RoomDetail? = nil, didSave: @escaping (CampusRoom) -> Void) {
        current = detail
        _original = State(initialValue:detail?.room)
        _title = State(initialValue:detail?.room.title ?? "")
        _about = State(initialValue:detail?.room.about ?? "")
        _theme = State(initialValue:detail?.room.theme ?? .sky)
        _listed = State(initialValue:detail?.room.discoverable ?? true)
        _muted = State(initialValue:detail?.muteAll ?? false)
        self.didSave = didSave
    }
    private var canEdit: Bool {
        guard let original else { return current == nil }
        return current?.permitsProfileEdit(from:original,viewer:viewer.user) == true
    }
    private var valid: Bool {
        !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            && title.utf16.count <= 40 && about.utf16.count <= 260
            && !picking && canEdit && page?.isActive(page,in:auth) == true
    }
    var body: some View {
        UniEditor {
            if !canEdit {
                Label("群资料已更新，请关闭后重新核对再修改。",systemImage:"arrow.clockwise")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                VStack(spacing:14) {
                    AvatarPickerButton(loadingChanged:{ picking = $0 },onPicked:{ image in
                        portrait = image
                        mediaID = nil
                        clearAvatar = false
                        key = UUID().uuidString
                    }) {
                        Group {
                            if let portrait { Image(uiImage:portrait).resizable().scaledToFill().frame(width:92,height:92).clipShape(Circle()) }
                            else { RoomIcon(theme:theme,size:92,avatarURL:clearAvatar ? nil : original?.avatarUrl) }
                        }
                        .id(theme).transition(reduceMotion ? .identity : .scale(scale:0.8).combined(with:.opacity))
                    }.accessibilityLabel("从相册选择群头像")
                    if portrait != nil || clearAvatar {
                        Button("恢复原头像") {
                            portrait = nil; clearAvatar = false; mediaID = nil
                            theme = original?.theme ?? .sky
                            key = UUID().uuidString
                        }.buttonStyle(.borderless).font(.footnote)
                    } else { Text("轻点头像选照片，或使用下方图案").font(.footnote).foregroundStyle(.secondary) }
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:48),spacing:5)],spacing:6) {
                        ForEach(RoomTheme.allCases) { item in
                            Button {
                                guard !picking else { return }
                                portrait = nil; mediaID = nil
                                clearAvatar = original?.avatarUrl != nil
                                key = UUID().uuidString
                                withAnimation(reduceMotion ? nil : UniMotion.transition) { theme = item }
                            } label: {
                                RoomIcon(theme:item,size:42)
                                    .scaleEffect(!custom && theme == item ? 0.86 : 1)
                                    .frame(width:48,height:48)
                                    .overlay { if !custom && theme == item { Circle().strokeBorder(UniColor.link,lineWidth:2) } }
                            }.buttonStyle(.plain).accessibilityLabel(item.title)
                                .accessibilityAddTraits(!custom && theme == item ? .isSelected : [])
                        }
                    }.sensoryFeedback(.selection,trigger:theme)
                }.padding(.vertical,8)
            }.listRowBackground(Color.clear)
            Section {
                TextField("群名",text:$title)
                TextField("介绍这个群，告诉同学聊些什么",text:$about,axis:.vertical).lineLimit(2...5)
            } footer: {
                Text("群名 \(title.utf16.count)/40     介绍 \(about.utf16.count)/260")
                    .foregroundStyle(valid || title.isEmpty ? UniColor.secondary : UniColor.danger)
            }
            Section {
                Toggle("允许同校学生申请",isOn:$listed)
            } footer: {
                Text(listed ? "本校同学能搜到群名和介绍。入群需要群主或管理员同意。" : "仅群主或管理员可以邀请同学，对方确认后加入。")
            }
            if original != nil {
                Section { Toggle("全员禁言",isOn:$muted) } footer: { Text("开启后仅群主和管理员可以发言。") }
            }
            if let issue { Text(issue).font(.footnote).foregroundStyle(UniColor.danger) }
        }.disabled(saving)
        .interactiveDismissDisabled(saving)
        .navigationTitle(original == nil ? "创建群聊" : "群资料").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            UniTopItem(placement:.cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
            UniTopItem(placement:.confirmationAction) {
                if saving { UniBusy() }
                else {
                    Button(original == nil ? "创建" : "保存") {
                        if original?.discoverable == true && !listed { confirming = true }
                        else { Task { await save() } }
                    }.disabled(!valid)
                }
            }
        }
        .uniConfirmationDialog("切换邀请制？当前等待审核的入群申请将被取消。",isPresented:$confirming,titleVisibility:.visible) {
            Button("切换为邀请制",role:.destructive) { Task { await save() } }
        }
        .onChange(of:about) { _,_ in key = UUID().uuidString }
        .onChange(of:listed) { _,_ in key = UUID().uuidString }
        .onChange(of:title) { _,_ in key = UUID().uuidString }
        .onAppear { if page == nil { page = CampusEditorSession(auth) } }
        .onDisappear { page = nil }
        .onChange(of:viewer) { _,_ in page = nil; dismiss() }
    }

    private func save() async {
        guard !saving, auth.isAuthenticated, valid, let ticket = page else { return }
        saving = true
        issue = nil
        defer { if ticket.isActive(page,in:auth) { saving = false } }
        do {
            if let portrait, mediaID == nil {
                guard let jpeg = portrait.jpegData(compressionQuality:0.91), jpeg.count <= 5 * 1024 * 1024 else {
                    throw URLError(.cannotDecodeContentData)
                }
                let uploaded = try await APIClient.shared.uploadImage(data:jpeg,filename:"room.jpg",purpose:"room",
                                                                     expectedRevision:ticket.revision)
                guard ticket.isActive(page,in:auth), !Task.isCancelled, canEdit else { return }
                mediaID = uploaded.id
            }
            let next = try await APIClient.shared.saveGroup(original,title:title.trimmingCharacters(in:.whitespacesAndNewlines),
                about:about,theme:theme,listed:listed,quiet:muted,requestKey:key,avatarMediaID:mediaID,clearAvatar:clearAvatar,
                expectedSchoolId:ticket.space.school,expectedRevision:ticket.revision)
            guard ticket.isActive(page,in:auth), !Task.isCancelled else { return }
            guard original == nil || next.room.id == original?.id else { throw URLError(.cannotParseResponse) }
            didSave(next.room)
            campusRoomChanged()
        } catch {
            guard ticket.isActive(page,in:auth), !Task.isCancelled else { return }
            issue = error.localizedDescription
            if original != nil, teamNeedsReview(error) { campusRoomChanged() }
        }
    }
}

struct RoomEntrance: View {
    let room: CampusRoom
    let action: (String,String) -> Void
    @State private var note = ""

    var body: some View {
        ScrollView {
            VStack(spacing:14) {
                RoomIcon(theme:room.theme,size:98,avatarURL:room.avatarUrl)
                Text(room.title).font(.title2.bold()).multilineTextAlignment(.center)
                Text("\(room.memberCount) 人 · 群号 \(String(room.id))").font(.subheadline).foregroundStyle(.secondary)
                if let about = room.about, !about.isEmpty { Text(about).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,8) }
                Divider().padding(.vertical,8)
                Group {
                    switch room.role {
                    case .invited:
                        Label("你收到了这个群的入群邀请",systemImage:"envelope.open")
                        Button("接受邀请") { action("ACCEPT","") }.buttonStyle(UniPrimaryButtonStyle())
                        Button("暂不加入",role:.destructive) { action("DECLINE","") }.frame(minHeight:44)
                    case .applied:
                        Label("已提交申请，等待审核",systemImage:"clock")
                        Button("撤回申请",role:.destructive) { action("CANCEL","") }.frame(minHeight:44)
                    default:
                        if room.discoverable {
                            TextField("打个招呼，介绍一下自己（选填）",text:$note,axis:.vertical)
                                .lineLimit(2...4).padding(14)
                                .background(UniColor.paper,in:RoundedRectangle(cornerRadius:16))
                            Text("\(note.utf16.count)/120").font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth:.infinity,alignment:.trailing)
                            Button("申请加入") { action("APPLY",note) }
                                .buttonStyle(UniPrimaryButtonStyle()).disabled(note.utf16.count>120)
                        } else {
                            Label("这个群仅接受邀请",systemImage:"lock")
                        }
                    }
                }
                Text("加入后可以查看新消息，入群前的聊天记录不会公开。")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(26).padding(.top,20)
        }
    }
}
