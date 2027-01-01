import SwiftUI
import UIKit
import UniPOCore
import UniPOUI

struct LoginView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.colorSchemeContrast) private var contrast

    @State private var phone = ""
    @State private var code = ""
    @State private var countdown = 0
    @State private var agreed = false
    private let agreementReminder = "请先阅读并同意用户协议和隐私政策"
    @State private var agreement: Agreement?
    @State private var loginMethod = LoginMethod.sms
    @State private var account = ""
    @State private var password = ""
    @State private var registration = RegistrationNickname()
    @State private var destination = AppConfig.apiBaseURL
    @State private var formID = UUID()
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var resend: SmsResendWindow?
    @ScaledMetric(relativeTo: .footnote) private var agreementFontSize: CGFloat = 13
    @FocusState private var focusedField: Field?

    private enum Field { case phone, code, nickname, account, password }
    private enum LoginMethod: String, Hashable { case sms, password }

    enum Agreement: String, Identifiable {
        case terms, privacy

        var id: String { rawValue }
        var title: String {
            self == .terms ? "用户协议" : "隐私政策"
        }
    }

    var body: some View {
        Group {
            if auth.isAuthenticated, auth.profile?.onboardingCompleted == false {
                OnboardingView().id(auth.authenticationRevision)
                    .environment(auth)
            } else {
                NavigationStack {
                    loginBody
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar(.hidden, for: .navigationBar)
                }
            }
        }
        .onDisappear {
            resend = nil
            countdown = 0
            password = ""
            code = ""
            formID = UUID()
        }
        .onChange(of:auth.profile?.id) { _,user in
            guard user != nil else { return }
            // Leaving onboarding via logout must open a fresh login form.
            phone = ""
            account = ""
            resetCredentials()
            agreed = false
            resend = nil
            countdown = 0
            loginMethod = .sms
        }
        .onChange(of: AppConfig.apiBaseURL) { _, new in
            destination = new
            phone = ""
            account = ""
            agreed = false
            resend = nil
            countdown = 0
            resetCredentials()
        }
    }

    private var loginBody: some View {
        ZStack {
            UniColor.surface.ignoresSafeArea()
                .onTapGesture { focusedField = nil }
                .accessibilityHidden(true)

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        topBar
                        Spacer(minLength: compactForm ? 8 : 24)
                        brand
                        Spacer(minLength: compactForm ? 16 : 28)
                        loginForm
                            .frame(maxWidth: 440)
                            .padding(.horizontal,textSize.isAccessibilitySize ? 18 : 28)
                        Spacer(minLength: 16)
                    }
                    .frame(minHeight: max(0, proxy.size.height - 14))
                    .padding(.bottom, 14)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
        }

        .interactiveDismissDisabled(auth.isLoggingIn)
        .privacySensitive()
        .overlay { if phase != .active { UniColor.surface.ignoresSafeArea() } }
        .onChange(of:phase) { _, state in
            if state == .background { password = ""; code = ""; formID = UUID() }
            if state == .active { countdown = resend?.remaining() ?? 0 }
        }
        .task(id:resend) { [snapshot = resend] in
            guard let snapshot else { return }
            while !Task.isCancelled, snapshot == resend {
                countdown = snapshot.remaining()
                guard countdown > 0 else { resend = nil; return }
                do { try await Task.sleep(for:.seconds(1)) } catch { return }
            }
        }
        .uniNavigationDestination(item: $agreement) { kind in
            LegalDocumentView(kind: kind.rawValue, fallbackTitle: kind.title)
                .toolbar(.visible, for: .navigationBar)
        }
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-focus-phone") {
                try? await Task.sleep(nanoseconds: 500_000_000)
                focusedField = .phone
            }
            if ProcessInfo.processInfo.arguments.contains("-agreement") {
                agreement = .terms
            }
            #endif
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                auth.dismissLogin()
            } label: {
                Image(systemName: "chevron.left")
                    .uniFont(15, weight: .semibold)
                    .foregroundStyle(UniColor.secondary)
                    .frame(width: 44, height: 44)
                    .background(UniColor.secondary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(auth.isLoggingIn)
            .accessibilityLabel("返回")
            .accessibilityIdentifier("login.back")
            Spacer()
            #if DEBUG && UNIPO_PERSONAL
            if !auth.isAuthenticated, focusedField == nil {
                TrialEntryButton().foregroundStyle(.primary).disabled(auth.isLoggingIn || auth.isRestoring)
            }
            #endif
            if focusedField != nil {
                Button("完成") {
                    focusedField = nil
                }
                .uniFont(14, weight: .semibold)
                .foregroundStyle(UniColor.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(UniColor.secondary.opacity(0.08), in: Capsule())
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private var compactForm: Bool { heightClass == .compact || textSize.isAccessibilitySize }

    private var brand: some View {
        VStack(spacing: 8) {
            if !compactForm {
                Image("scene_campus").resizable().scaledToFill().frame(maxWidth:.infinity).frame(height:125)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityHidden(true)
            }
            Text("登录我的校园").uniFont(24, weight: .bold).foregroundStyle(UniColor.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var loginForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            if AppConfig.passwordLoginAvailable {
                UniChoiceBar("登录方式",selection:$loginMethod, [(.sms,"短信登录"),(.password,"密码登录")])
                .disabled(auth.isSendingCode || auth.isLoggingIn)
                .onChange(of:loginMethod) { _, _ in
                    focusedField = nil
                    resetCredentials()
                }
            }
            Group {
                if loginMethod == .sms { phoneContent }
                else { accountContent }
            }
            .disabled(auth.isLoggingIn)
            if let error = auth.errorMessage {
                Text(error).font(.footnote.weight(.medium)).foregroundStyle(UniColor.danger)
                    .accessibilityIdentifier("login.error")
            }
            agreementRow
                .disabled(auth.isLoggingIn || auth.isSendingCode)
            Button {
                let expected = formID
                Task { await submit(expected) }
            } label: {
                Group {
                    if auth.isLoggingIn { UniBusy().tint(.white) }
                    else { Text(loginMethod == .sms ? "登录 / 注册" : "登录").font(.headline) }
                }
                .foregroundStyle(.white)
                .padding(.vertical,12)
                .frame(maxWidth:.infinity,minHeight:54)
                .background(UniColor.actionFill,in:RoundedRectangle(cornerRadius:UniRadius.tile,style:.continuous))
            }
            .buttonStyle(TactileButton(scale:0.98, preserveBusyLabel:auth.isLoggingIn))
            .disabled(!canSubmit)
            .accessibilityLabel(auth.isLoggingIn ? "正在登录" : loginMethod == .sms ? "登录或注册" : "登录")
            .accessibilityIdentifier("login.submit")
        }
    }

    private var accountContent: some View {
        VStack(alignment:.leading,spacing:14) {
            TextField("账号或邮箱",text:$account)
                .onChange(of:account) { _, _ in
                    password = ""
                    formID = UUID()
                    auth.errorMessage = nil
                }
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField,equals:.account)
                .submitLabel(.next)
                .onSubmit { focusedField = .password }
                .padding(.horizontal,14)
                .frame(minHeight:54)
                .background(UniColor.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:UniRadius.button,style:.continuous))
                .accessibilityIdentifier("login.account")
            SecureField("密码",text:$password)
                .textContentType(.password)
                .focused($focusedField,equals:.password)
                .submitLabel(.go)
                .onSubmit {
                    let expected = formID
                    Task { await submit(expected) }
                }
                .padding(.horizontal,14)
                .frame(minHeight:54)
                .background(UniColor.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:UniRadius.button,style:.continuous))
                .accessibilityIdentifier("login.password")
        }
        .font(.body.weight(.medium)).foregroundStyle(UniColor.ink)
    }

    private var phoneContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("未注册的手机号会自动创建账号")
                .font(.footnote).foregroundStyle(UniColor.secondary)
                .accessibilityIdentifier("login.phone.title")
            let phoneLayout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading,spacing:5)) : AnyLayout(HStackLayout(spacing:0))
            phoneLayout {
                Text("+86")
                    .uniFont(16, weight: .semibold)
                    .foregroundStyle(UniColor.secondary)
                    .padding(.horizontal, 14)
                    .accessibilityHidden(true)
                if !textSize.isAccessibilitySize { Rectangle().fill(UniColor.secondary.opacity(0.12)).frame(width: 1, height: 22) }
                TextField("", text: $phone, prompt: Text("请输入手机号").foregroundStyle(UniColor.tertiary))
                    .focused($focusedField, equals: .phone)
                    .keyboardType(.numberPad)
                    .textContentType(.telephoneNumber)
                    .uniFont(17, weight: .semibold)
                    .foregroundStyle(UniColor.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .disabled(auth.isSendingCode)
                    .accessibilityLabel("中国大陆手机号，区号加 86")
                    .accessibilityIdentifier("login.phone")
                    .onChange(of: phone) { previous, newValue in
                        let digits = CampusLogin.mobileInput(newValue)
                        phone = digits
                        guard digits != CampusLogin.mobileInput(previous) else { return }
                        code = ""
                        formID = UUID()
                        if CampusLogin.isMobile(CampusLogin.mobileInput(previous)) {
                            registration = RegistrationNickname()
                        }
                        resend = nil
                        countdown = 0
                        auth.errorMessage = nil
                    }
            }
            .padding(.vertical,textSize.isAccessibilitySize ? 10 : 0)
            .frame(minHeight: 54)
            .background(UniColor.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous)
                    .stroke(UniColor.mist, lineWidth: 1)
            )

            let codeLayout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:10)) : AnyLayout(HStackLayout(spacing:10))
            codeLayout {
                TextField("", text: $code, prompt: Text("4 位验证码").foregroundStyle(UniColor.tertiary))
                    .focused($focusedField, equals: .code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .uniFont(17, weight: .semibold)
                    .foregroundStyle(UniColor.ink)
                    .padding(.horizontal, 14)
                    .accessibilityLabel("4 位短信验证码")
                    .accessibilityIdentifier("login.code")
                    .onChange(of: code) { _, newValue in
                        code = CampusLogin.codeInput(newValue)
                    }
                    .frame(minHeight: 54)
                    .background(UniColor.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))

                Button {
                    let expected = formID
                    Task { await sendCode(expected) }
                } label: {
                    Group {
                        if auth.isSendingCode {
                            UniBusy().tint(UniColor.link)
                        } else {
                            Text(countdown > 0 ? "\(countdown) 秒后重发" : "获取验证码")
                                .uniFont(13, weight: .semibold)
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(countdown > 0 ? UniColor.secondary : UniColor.link)
                    .padding(.horizontal,12)
                    .frame(minWidth:100,maxWidth:textSize.isAccessibilitySize ? .infinity : nil,minHeight:54)
                    .background(UniColor.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous)
                            .stroke(UniColor.mist, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canRequestCode)
                .accessibilityLabel(auth.isSendingCode ? "正在请求验证码" : countdown > 0 ? "\(countdown) 秒后重发" : "获取验证码")
                .accessibilityIdentifier("login.send-code")
            }
            VStack(alignment: .leading, spacing: 7) {
                let nicknameLayout = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment:.leading, spacing:2))
                    : AnyLayout(HStackLayout(spacing:12))
                nicknameLayout {
                    Text("公开昵称").font(.subheadline.weight(.medium)).fixedSize()
                    HStack(spacing:4) {
                        TextField("", text: $registration.entry, prompt: Text(registration.suggestion).foregroundStyle(UniColor.tertiary))
                            .textContentType(.nickname)
                            .autocorrectionDisabled()
                            .focused($focusedField, equals: .nickname)
                            .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
                            .frame(minHeight:44)
                            .accessibilityLabel("首次注册的公开昵称")
                            .accessibilityHint("留空使用\(registration.suggestion)")
                            .accessibilityIdentifier("login.nickname")
                        if registration.entry.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                            Button {
                                registration = RegistrationNickname(previous:registration.suggestion)
                            } label: {
                                Image(systemName:"dice").frame(width:44,height:44)
                            }
                            .buttonStyle(.plain).accessibilityLabel("换一个建议昵称")
                            .accessibilityIdentifier("login.nicknameShuffle")
                        }
                    }
                }
                .foregroundStyle(UniColor.ink).padding(.horizontal, 14).frame(minHeight: 50)
                .background(UniColor.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: UniRadius.button, style: .continuous))
                if let warning = registration.warning(phone:phone) {
                    Text(warning).font(.footnote).foregroundStyle(UniColor.danger)
                } else {
                    Text("首次注册留空就用建议名，已有账号保留原昵称。")
                        .font(.footnote).foregroundStyle(UniColor.secondary)
                }
            }
        }
    }

    private var agreementRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Button {
                agreed.toggle()
                if agreed && auth.errorMessage == agreementReminder { auth.errorMessage = nil }
            } label: {
                Image(systemName: agreed ? "checkmark.circle.fill" : "circle")
                    .uniFont(18, weight: .semibold)
                    .foregroundStyle(agreed || contrast == .increased ? UniColor.link : UniColor.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { dimensions in
                // Align the symbol centre with the first text line, while retaining a 44pt hit target.
                let font = UIFont.systemFont(ofSize: agreementFontSize, weight: .semibold)
                return dimensions[VerticalAlignment.center] + font.ascender - font.lineHeight / 2
            }
            .accessibilityLabel(agreed ? "已同意协议" : "同意用户协议和隐私政策")
            .accessibilityAddTraits(agreed ? .isSelected : [])
            .accessibilityIdentifier("login.agreement")

            Text(agreementText)
                .font(.system(size: agreementFontSize, weight: .semibold))
                .foregroundStyle(contrast == .increased ? UniColor.ink : UniColor.secondary)
                .tint(UniColor.link)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.scheme == "unipo-agreement" else { return .discarded }
                    switch url.host {
                    case "terms": agreement = .terms
                    case "privacy": agreement = .privacy
                    default: return .discarded
                    }
                    return .handled
                })
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var agreementText: AttributedString {
        var text = AttributedString("我已阅读并同意")
        var terms = AttributedString("《用户协议》")
        terms.link = URL(string: "unipo-agreement://terms")
        text.append(terms)
        text.append(AttributedString("和"))
        var privacy = AttributedString("《隐私政策》")
        privacy.link = URL(string: "unipo-agreement://privacy")
        text.append(privacy)
        return text
    }

    private var isValidPhone: Bool { CampusLogin.isMobile(phone) }

    private func resetCredentials() {
        formID = UUID()
        password = ""
        code = ""
        registration = RegistrationNickname()
        auth.errorMessage = nil
    }

    private var canRequestCode: Bool {
        destination == AppConfig.apiBaseURL && loginMethod == .sms && isValidPhone &&
            countdown == 0 && !auth.isSendingCode && !auth.isLoggingIn
    }

    private var canSubmit: Bool {
        guard destination == AppConfig.apiBaseURL, agreed, !auth.isLoggingIn, !auth.isSendingCode else { return false }
        if loginMethod == .sms { return isValidPhone && code.count == 4 && registration.warning(phone:phone) == nil }
        return AppConfig.passwordLoginAvailable &&
            !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    private func submit(_ expected: UUID) async {
        guard expected == formID, canSubmit, phase == .active, auth.loginRequested else { return }
        focusedField = nil
        switch loginMethod {
        case .sms: await auth.smsLogin(phone:phone,code:code,nickname:registration.resolved)
        case .password: await auth.login(email: account.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        }
        if auth.isAuthenticated { password = ""; code = "" }
    }

    private func sendCode(_ expected: UUID) async {
        guard expected == formID, canRequestCode, phase == .active, auth.loginRequested else { return }
        guard agreed else { auth.errorMessage = agreementReminder; return }
        let number = phone
        let success = await auth.requestSmsCode(phone:number)
        guard success, expected == formID, destination == AppConfig.apiBaseURL,
              loginMethod == .sms, auth.loginRequested, number == phone else { return }
        let wait = SmsResendWindow()
        resend = wait
        countdown = wait.remaining()
        if phase == .active { focusedField = .code }
    }
}
