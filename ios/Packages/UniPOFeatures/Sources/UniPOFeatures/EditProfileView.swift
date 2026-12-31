import SwiftUI
import PhotosUI
import UIKit
import UniPOCore
import UniPOUI

/// 编辑资料：引导里填过的昵称、简介、性别、出生年份、星座、MBTI 和三个展示开关，之后都在这里改。
/// 只提交改动过的字段；学校、专业和入学年份走「成长背景」，年级由入学年份推算。
struct EditProfileView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduce
    private enum Field: Hashable { case nickname, bio }
    @FocusState private var focus: Field?

    private let owner: Int64
    @State private var portrait: UIImage?
    @State private var backgroundEdit: ProfileBackgroundEdit = .unchanged
    @State private var cover: UIImage?
    @State private var framing: CropImage?
    @State private var confirmDefault = false
    @State private var loadingPortrait = false
    @State private var loadingCover = false
    @State private var photo: PhotosPickerItem?
    @State private var original: ProfileEdit
    @State private var edit: ProfileEdit
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var confirmDiscard = false
    @State private var showBackground = false

    /// 作为单独弹出的页面时总显示「取消」；从设置里推入时用系统返回键，有改动才换成「取消」。
    private let modal: Bool

    init(profile: UserProfile, modal: Bool = false) {
        self.owner = profile.id
        self.modal = modal
        let value = ProfileEdit(profile: profile)
        _original = State(initialValue: value)
        _edit = State(initialValue: value)
    }

    private var hasChanges: Bool {
        portrait != nil || backgroundEdit != .unchanged || !edit.changes(from: original).isEmpty
    }
    private var readingPhotos: Bool { loadingPortrait || loadingCover || photo != nil || framing != nil }

    private var stacked: Bool { typeSize >= .xxLarge }

    private var editor: some View {
        ScrollView {
            if let profile = auth.profile, profile.id == owner {
                VStack(spacing: 0) {
                    banner(profile)
                    VStack(alignment: .leading, spacing: 0) {
                        portraitAndName(profile)
                        imageActions(profile)
                        introduction
                    }
                    .padding(.horizontal, 20).padding(.bottom, 18)
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                    .background(UniColor.surface)
                    VStack(spacing: 14) {
                        personalInformation
                            .padding(16).uniGroupedSurface()
                        visibility
                            .padding(16).uniGroupedSurface()
                        campus
                            .padding(16).uniGroupedSurface()
                    }
                    .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 28)
                    .frame(maxWidth: 700)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(UniColor.ink)
        .background(alignment: .top) {
            Color.clear.frame(height: 1).background(UniColor.surface, ignoresSafeAreaEdges: .top)
        }
        .background(UniColor.paper.ignoresSafeArea())
        .disabled(isSaving)
    }

    private var photoEditor: some View {
        editor
            .interactiveDismissDisabled(isSaving || hasChanges)
            .onChange(of: auth.authenticationRevision) { _, _ in
                focus = nil
                showBackground = false
                photo = nil
                framing = nil
                cover = nil
                portrait = nil
                backgroundEdit = .unchanged
                dismiss()
            }
            .task(id: photo) { if let photo { await loadCover(photo) } }
            .fullScreenCover(item:$framing) { selected in
                BannerFraming(format:.profile,image:selected.image,cancel:{ framing = nil }) { data in
                    guard framing?.id == selected.id, auth.profile?.id == owner, !isSaving else { return }
                    framing = nil
                    guard let preview = UIImage(data:data) else {
                        errorMessage = ProfileBackgroundImage.Failure.unsupported.localizedDescription
                        return
                    }
                    backgroundEdit = .replacement(data)
                    cover = preview
                }
            }
    }

    var body: some View {
        photoEditor
            .navigationTitle("编辑资料")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(hasChanges || isSaving)
            .toolbar {
                if hasChanges || modal {
                    UniTopItem(placement: .topBarLeading) {
                        Button("取消") { if hasChanges { confirmDiscard = true } else { dismiss() } }.disabled(isSaving)
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") { focus = nil }
                }
                UniTopItem(placement: .topBarTrailing) {
                    if isSaving {
                        UniBusy()
                    } else {
                        Button("保存") { Task { await save() } }
                            .fontWeight(.semibold)
                            .disabled(!hasChanges || readingPhotos || edit.validationMessage != nil)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if hasChanges, let message = edit.validationMessage {
                    Text(message)
                        .uniFont(12, weight: .semibold)
                        .foregroundStyle(UniColor.danger)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(UniColor.surface)
                }
            }
            .confirmationDialog("放弃这次修改？", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .alert("未能完成操作", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .fullScreenCover(isPresented: $showBackground) {
                if let profile = auth.profile, profile.id == owner {
                    GrowthBackgroundSheet(profile: profile) {}.environment(auth)
                }
            }
    }

    private var backgroundSummary: String {
        guard let profile = auth.profile else { return "" }
        let parts = [profile.entryYear.map { "\($0) 级" }, profile.major ?? profile.college].compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "未填写" : parts.joined(separator: " · ")
    }

    // MARK: - Cover, portrait and nickname

    private func banner(_ profile: UserProfile) -> some View {
        let url = backgroundEdit == .useDefault ? nil : profile.backgroundUrl
        return Color.clear
            .aspectRatio(BannerFrame.Format.profile.aspect, contentMode: .fit)
            .overlay {
                ProfileBackdrop(url: url, local: cover, preview: true)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Group {
                        if loadingCover { UniBusy() }
                        else {
                            HStack(spacing: 6) {
                                ServiceGlyph(.photograph, size: 17)
                                Text("更换背景")
                            }
                        }
                    }
                    .uniFont(13, weight: .semibold).foregroundStyle(UniColor.ink)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(UniColor.surface, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(readingPhotos)
                .accessibilityLabel("更换背景")
                .accessibilityIdentifier("profile.background-picker")
                .padding(.leading, 118).padding(.trailing, 18).padding(.bottom, 10)
            }
    }

    private func portraitAndName(_ profile: UserProfile) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 17))
        return layout {
            AvatarPickerButton(loadingChanged: { loadingPortrait = $0 }, onPicked: { portrait = $0 }) {
                Group {
                    if let portrait {
                        Image(uiImage: portrait).resizable().scaledToFill()
                            .frame(width: 84, height: 84).clipShape(Circle())
                    } else {
                        UniAvatar(url: profile.avatarUrl, name: profile.nickname, size: 84, shape: .circle)
                    }
                }
                .overlay(Circle().strokeBorder(UniColor.surface, lineWidth: 3))
            }
            .accessibilityLabel("更换头像")
            .accessibilityIdentifier("profile.avatar-picker")
            .disabled(loadingCover || photo != nil || framing != nil)

            VStack(alignment: .leading, spacing: 0) {
                fieldHeading("昵称", count: edit.trimmedNickname.count,
                             limit: ProfileEdit.nicknameLimit, field: .nickname)
                HStack(spacing: 6) {
                    TextField("昵称", text: $edit.nickname)
                        .uniFont(21, weight: .semibold)
                        .textInputAutocapitalization(.never)
                        .focused($focus, equals: .nickname)
                        .submitLabel(.next)
                        .onSubmit { focus = .bio }
                        .accessibilityLabel("昵称")
                        .accessibilityIdentifier("profile.nickname")
                    Button { focus = .nickname } label: {
                        ServiceGlyph(.pencil, size: 17, ink: focus == .nickname ? UniColor.link : UniColor.secondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButton()).accessibilityLabel("修改昵称")
                    .padding(.trailing, -11)
                }
                rule(.nickname)
            }
            .padding(.top, stacked ? 0 : 43)
        }
        .padding(.top, -31)
    }

    @ViewBuilder private func imageActions(_ profile: UserProfile) -> some View {
        if portrait != nil || backgroundEdit != .unchanged || profile.backgroundUrl?.isEmpty == false {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                 : AnyLayout(HStackLayout(spacing: 20))
            if backgroundEdit != .unchanged {
                Text(backgroundEdit == .useDefault ? "保存后将恢复默认背景" : "保存后，访问主页的同学就能看到新背景。")
                    .uniFont(13).foregroundStyle(UniColor.secondary).padding(.top, 12)
            }
            layout {
                if portrait != nil {
                    Button("撤销头像") { portrait = nil }.frame(minHeight: 44)
                }
                if backgroundEdit != .unchanged {
                    Button("撤销背景") { backgroundEdit = .unchanged; cover = nil }
                        .frame(minHeight: 44).accessibilityIdentifier("profile.background-undo")
                } else if profile.backgroundUrl?.isEmpty == false {
                    Button("恢复默认背景") { confirmDefault = true }
                        .frame(minHeight: 44).accessibilityIdentifier("profile.background-default")
                        .confirmationDialog("恢复默认背景？", isPresented: $confirmDefault, titleVisibility: .visible) {
                            Button("恢复默认背景") { backgroundEdit = .useDefault; cover = nil }
                            Button("取消", role: .cancel) {}
                        } message: { Text("保存前可以撤销。") }
                }
            }
            .buttonStyle(TactileButton()).uniFont(13, weight: .medium)
            .foregroundStyle(UniColor.link).disabled(readingPhotos)
        }
    }

    private func fieldHeading(_ title: String, count: Int, limit: Int, field: Field) -> some View {
        HStack(spacing: 8) {
            Text(title).uniFont(13, weight: .medium)
                .foregroundStyle(focus == field ? UniColor.link : UniColor.secondary)
            Spacer(minLength: 0)
            Text("\(count)/\(limit)")
                .uniFont(12).monospacedDigit()
                .contentTransition(reduce ? .identity : .numericText())
                .animation(reduce ? nil : UniMotion.feedback, value: count)
                .foregroundStyle(count > limit ? UniColor.danger : UniColor.tertiary)
                .accessibilityLabel("已输入 \(count) 字，最多 \(limit) 字")
        }
    }

    private func rule(_ field: Field? = nil) -> some View {
        let active = field != nil && focus == field
        return Rectangle().fill(active ? UniColor.link : UniColor.mist)
            .frame(height: active ? 1.5 : 0.7)
            .animation(reduce ? nil : UniMotion.feedback, value: active)
            .accessibilityHidden(true)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 9) {
            fieldHeading("个人简介", count: edit.trimmedBio.count, limit: ProfileEdit.bioLimit, field: .bio)
            TextField("一句话介绍自己", text: $edit.bio, axis: .vertical)
                .uniFont(16).lineSpacing(3).lineLimit(1...6)
                .focused($focus, equals: .bio)
                .accessibilityLabel("一句话介绍自己")
                .accessibilityIdentifier("profile.bio")
            rule(.bio)
        }
        .padding(.top, 16)
    }

    // MARK: - Basic data and privacy

    private var personalInformation: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
                            count: stacked ? 1 : 2)
        return VStack(alignment: .leading, spacing: 0) {
            sectionHeading("个人信息")
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                genderPicker
                birthPicker
                choice("星座", selection: $edit.zodiac,
                       [("", "不填")] + ProfileEdit.zodiacs.map { ($0, $0 + "座") })
                choice("MBTI", selection: $edit.mbti,
                       [("", "不填")] + ProfileEdit.mbtis.map { ($0, $0) })
            }
            Text("性别和出生年份填好后可修改，无法清空。可在下方关闭展示。")
                .uniFont(12).foregroundStyle(UniColor.tertiary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 13)
        }
    }

    private var genderPicker: some View {
        let selection = Binding(get: { edit.gender ?? "" }, set: { edit.gender = $0.isEmpty ? nil : $0 })
        var choices = [("male", "男生"), ("female", "女生"), ("other", "其他")]
        if original.gender == nil { choices.insert(("", "未填写"), at: 0) }
        return choice("性别", selection: selection, choices)
    }

    private var birthPicker: some View {
        let selection = Binding(get: { edit.birthYear ?? 0 }, set: { edit.birthYear = $0 == 0 ? nil : $0 })
        var choices = ProfileEdit.birthYears().map { ($0, String($0) + " 年") }
        if original.birthYear == nil { choices.insert((0, "未填写"), at: 0) }
        return choice("出生年份", selection: selection, choices)
    }

    private func choice<Value: Hashable>(_ title: String, selection: Binding<Value>,
                                          _ entries: [(Value, String)]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).uniFont(13, weight: .medium).foregroundStyle(UniColor.secondary)
            UniSelectionField(title, selection: selection, entries, compact: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
        .background(UniColor.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var visibility: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading("主页展示")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    visibilitySwitch("性别", selection: $edit.showGender).fixedSize()
                    Spacer(minLength: 2)
                    visibilitySwitch("年龄", selection: $edit.showAge).fixedSize()
                    Spacer(minLength: 2)
                    visibilitySwitch("年级", selection: $edit.showGrade).fixedSize()
                }
                VStack(spacing: 4) {
                    visibilitySwitch("性别", selection: $edit.showGender)
                    visibilitySwitch("年龄", selection: $edit.showAge)
                    visibilitySwitch("年级", selection: $edit.showGrade)
                }
            }
            Text("关闭后，其他同学在你的主页上看不到对应信息。")
                .uniFont(12).foregroundStyle(UniColor.tertiary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 9)
        }
    }

    private func visibilitySwitch(_ title: String, selection: Binding<Bool>) -> some View {
        Toggle(isOn: selection) {
            Text(title).uniFont(15, weight: .medium).foregroundStyle(UniColor.ink)
        }
        .toggleStyle(.switch).tint(UniColor.link)
        .frame(minHeight: 44)
        .accessibilityLabel("在主页展示" + title)
    }

    private var campus: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading("成长背景")
            Button { focus = nil; showBackground = true } label: {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        ServiceGlyph(.growth, size: 23)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("学校、专业与入学年份").uniFont(15, weight: .medium)
                        Text(backgroundSummary).uniFont(13).foregroundStyle(UniColor.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold)).foregroundStyle(UniColor.tertiary)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileButton(scale: 0.985))
            Text("年级按入学年份推算，用来匹配你当前阶段的成长任务。")
                .uniFont(12).foregroundStyle(UniColor.tertiary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title).uniFont(16, weight: .semibold).foregroundStyle(UniColor.ink)
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 12)
    }

    @MainActor private func loadCover(_ choice: PhotosPickerItem) async {
        guard !isSaving, auth.profile?.id == owner else { return }
        let revision=auth.authenticationRevision
        loadingCover=true
        defer { if photo == choice { loadingCover=false; photo=nil } }
        do {
            guard let raw = try await choice.loadTransferable(type:Data.self) else {
                throw ProfileBackgroundImage.Failure.unsupported
            }
            try Task.checkCancellation()
            let image = try await Task.detached(priority:.userInitiated) {
                try BannerImaging.decode(raw)
            }.value
            guard !Task.isCancelled, photo == choice, revision == auth.authenticationRevision,
                  auth.profile?.id == owner else { return }
            framing = CropImage(image:image)
        } catch {
            if !Task.isCancelled, photo == choice, revision == auth.authenticationRevision {
                errorMessage=error.localizedDescription
            }
        }
    }

    @MainActor private func save() async {
        guard !isSaving, !readingPhotos, hasChanges, edit.validationMessage == nil,
              auth.profile?.id == owner else { return }
        let revision = auth.authenticationRevision
        let school = auth.profile?.schoolId
        func current() -> Bool {
            !Task.isCancelled && revision == auth.authenticationRevision &&
                owner == auth.profile?.id && school == auth.profile?.schoolId
        }
        var body = edit.changes(from:original)
        isSaving = true
        defer { isSaving = false }
        do {
            if let portrait {
                guard let data=portrait.jpegData(compressionQuality:0.89) else {
                    throw ProfileBackgroundImage.Failure.unsupported
                }
                let result = try await APIClient.shared.uploadImage(data:data,filename:"avatar.jpg",purpose:"avatar")
                guard current() else { return }
                body["avatarUrl"]=result.url
            }
            if let coverData = backgroundEdit.needsUpload {
                let result = try await APIClient.shared.uploadImage(data:coverData,filename:"background.jpg",purpose:"background")
                guard current() else { return }
                try backgroundEdit.uploaded(result)
            }
            if let value = try backgroundEdit.field() { body["backgroundUrl"] = value }
            guard current() else { return }
            let updated = try await APIClient.shared.updateProfile(body)
            guard current(), updated.id == owner else { return }
            auth.applyProfile(updated)
            original = ProfileEdit(profile:updated)
            edit = original
            self.portrait=nil
            guard backgroundEdit.confirmed(by:updated.backgroundUrl) else {
                errorMessage = "其他资料已保存，背景尚未确认。请重试或撤销背景修改。"
                return
            }
            self.cover=nil
            backgroundEdit = .unchanged
            dismiss()
        } catch {
            if current() { errorMessage=error.localizedDescription }
        }
    }
}
