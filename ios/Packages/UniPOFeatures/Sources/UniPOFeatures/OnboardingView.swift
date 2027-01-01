import SwiftUI
import UniPOCore
import UniPOUI

/// 唯一必填项是昵称。选填资料留在个人主页，使用应用不依赖上传服务。
struct OnboardingView: View {
    @Environment(AuthStore.self) private var auth
    @State private var nickname = ""
    @State private var background = GrowthBackgroundStore()
    @State private var personalize = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var prepared = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase

    private var cleanName: String { nickname.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        (1...40).contains(cleanName.utf16.count) && (!personalize || background.canSave)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !type.isAccessibilitySize {
                        SchoolIllustration().frame(height: 82).aspectRatio(1.85, contentMode: .fit)
                            .accessibilityHidden(true)
                    }
                    Text("同学，怎么称呼你？").font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("公开昵称会展示给同学，可以直接用建议名。头像和个人资料可以以后再填。")
                        .foregroundStyle(UniColor.secondary)
                    TextField("昵称", text: $nickname, axis:.vertical).textContentType(.nickname)
                        .lineLimit(1...3).padding(.horizontal,14).padding(.vertical,10)
                        .frame(minHeight:50).background(UniColor.surface,in:RoundedRectangle(cornerRadius:UniRadius.button))
                        .accessibilityLabel("昵称").accessibilityIdentifier("onboarding.nickname")
                        .privacySensitive()
                    if cleanName.utf16.count > 40 {
                        Text("昵称过长，请缩短后重试。").font(.footnote).foregroundStyle(UniColor.danger)
                    }
                    Toggle("选择学校和入学年份", isOn: $personalize).font(.headline)
                    if personalize {
                        GrowthBackgroundForm(store: background)
                    } else {
                        Text("先逛逛默认校园。之后点首页校名，就能切换到自己的学校。")
                            .font(.subheadline).foregroundStyle(UniColor.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(UniColor.danger)
                    }
                    Button {
                        Task { await finish() }
                    } label: {
                        if isSaving {
                            UniBusy().tint(UniColor.actionInk).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        else { Text("进入校园").frame(maxWidth: .infinity, minHeight: 44) }
                    }
                    .buttonStyle(UniAction(primary: true, preserveBusyLabel: isSaving)).disabled(!valid)
                    .accessibilityLabel(isSaving ? "正在保存资料" : "进入校园")
                    .accessibilityIdentifier("onboarding.submit")
                    Button("退出账号") { Task { await auth.logout() } }.frame(minHeight: 44)
                }.frame(maxWidth:520).padding(22).disabled(isSaving)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(UniColor.paper).navigationTitle("欢迎来到校园")
            .navigationBarTitleDisplayMode(.inline)
        }
        .overlay { if phase != .active { Color(uiColor:.systemBackground).ignoresSafeArea() } }
        .onAppear {
            guard !prepared else { return }
            prepared = true
            nickname = RegistrationNickname().onboardingName(auth.profile?.nickname)
            background = GrowthBackgroundStore(profile: auth.profile)
        }
    }

    private func finish() async {
        guard phase == .active, valid, !isSaving, let owner = auth.profile?.id else { return }
        let revision = auth.authenticationRevision
        let name = cleanName
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        if personalize {
            guard let saved = await background.save() else {
                errorMessage = background.errorMessage ?? "学校资料未保存，可以取消选择，稍后再填。"
                return
            }
            guard !Task.isCancelled, auth.authenticationRevision == revision, auth.profile?.id == owner else { return }
            guard saved.id == owner, saved.schoolId == background.schoolID else {
                errorMessage = "学校资料未确认，请重新保存。"
                return
            }
            auth.applyProfile(saved)
        }
        do {
            try await auth.completeOnboarding(OnboardingInput(
                nickname: name, gender: nil, birthYear: nil, grade: nil, zodiac: nil, mbti: nil,
                signature: nil, showGender: false, showAge: false, showGrade: false, avatarUrl: nil))
        } catch {
            guard !Task.isCancelled, auth.authenticationRevision == revision, auth.profile?.id == owner else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "保存失败，请重试"
        }
    }
}
