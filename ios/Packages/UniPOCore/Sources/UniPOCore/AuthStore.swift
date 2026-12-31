import Foundation
import Observation

protocol AuthenticationAPI {
    func advanceAuthenticationRevision(_ revision: UInt64, clearToken: Bool)
    func setUnauthorizedHandler(_ handler: @escaping @Sendable (UInt64) async -> Void)
    func setAccessToken(_ token: String?, revision: UInt64) async
    func me(accessToken: String) async throws -> UserProfile
    func refresh(refreshToken: String) async throws -> AuthSession
    func requestSmsCode(phone: String) async throws -> SmsCodeResponse
    func smsLogin(phone: String, code: String, nickname: String?) async throws -> AuthSession
    func login(email: String, password: String) async throws -> AuthSession
    func completeOnboarding(_ input: OnboardingInput) async throws -> UserProfile
    func deleteAccount() async throws -> Bool
    func logout(accessToken: String?, refreshToken: String?) async
}

extension APIClient: AuthenticationAPI {}

@Observable
@MainActor
public final class AuthStore {
    public static let shared = AuthStore()
    public private(set) var session: AuthSession?
    public private(set) var isRestoring = false
    public private(set) var recoveryError: String?
    public private(set) var isLoggingIn = false
    public private(set) var isSendingCode = false
    public var errorMessage: String?
    public var loginRequested = false
    #if DEBUG && UNIPO_PERSONAL
    /// A local read failure must not start a network login, load an empty
    /// campus or clear the person's prior selection.
    public private(set) var trialReadFailed = false
    #endif

    private let credentials: any SessionCredentialStore
    private let api: any AuthenticationAPI
    private var revision: UInt64 = 0
    private var recoveryTask: Task<Void, Never>?
    private var codeRequestID: UUID?
    private var restorationSuppressed = false
    private var recoveryExpectedUserID: Int64?
    private var accessWasRejected = false

    public convenience init() {
        #if DEBUG && UNIPO_PERSONAL
        let local = TrialEnvironment.shared.offline
        self.init(api: APIClient.shared, credentials: TrialCredentials(), restoreAutomatically: !local)
        if local {
            do { try switchTrialIdentity(nil) }
            catch {
                self.trialReadFailed = true
                self.errorMessage = "暂时无法读取体验校园，请重试"
            }
        }
        #else
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorSample.current != nil || SimulatorSample.guestFixtures {
            self.init(api: APIClient.shared, credentials: SampleCredentials(), restoreAutomatically: false)
            return
        }
        #endif
        self.init(api: APIClient.shared, credentials: KeychainSessionCredentialStore(), restoreAutomatically: true)
        #endif
    }

    #if DEBUG && UNIPO_PERSONAL
    public var usingTrialCampus: Bool {
        session?.token.hasPrefix("qinglan.personal.") == true && TrialEnvironment.shared.offline
    }

    public func switchTrialIdentity(_ id: Int64?) throws {
        guard !isLoggingIn, !isSendingCode, !isRestoring, usingTrialCampus || session == nil else {
            throw APIError.server(code:"ACCOUNT",message:"请先退出当前校园账号，再切换到体验校园",status:409)
        }
        let result = try TrialCampus.shared.activate(id)
        let current = beginOperation()
        api.advanceAuthenticationRevision(current,clearToken:true)
        RealtimeClient.shared.disconnect()
        TrialEnvironment.shared.use(nil)
        trialReadFailed = false
        APIClient.shared.selectLocalStudent(result.token,revision:current)
        session = result
        loginRequested = false
        errorMessage = nil
        recoveryError = nil
        recoveryExpectedUserID = nil
        accessWasRejected = false
        restorationSuppressed = false
    }

    public func useSchoolService(_ base: URL) async throws {
        guard TrialEnvironment.schoolURL(base.absoluteString) == base, !isLoggingIn,
              !isSendingCode, !isRestoring, usingTrialCampus || session == nil else {
            throw APIError.server(code:"SERVICE",message:"请先退出已登录的校园服务",status:409)
        }
        let current = beginOperation()
        api.advanceAuthenticationRevision(current,clearToken:true)
        RealtimeClient.shared.disconnect()
        TrialCampus.shared.end()
        session = nil
        recoveryExpectedUserID = nil
        accessWasRejected = false
        restorationSuppressed = false
        errorMessage = nil
        loginRequested = false
        TrialEnvironment.shared.use(base)
        trialReadFailed = false
        await restore()
    }
    #endif

    init(api: any AuthenticationAPI, credentials: any SessionCredentialStore, restoreAutomatically: Bool = false) {
        self.api = api
        self.credentials = credentials
        api.setUnauthorizedHandler { [weak self] requestRevision in
            await self?.recoverAfterUnauthorized(requestRevision: requestRevision)
        }
        if restoreAutomatically {
            isRestoring = true
            Task { await restore() }
        }
    }

    public var isAuthenticated: Bool { session != nil }
    public var profile: UserProfile? { session?.user }
    public var isSessionRecoveryPending: Bool {
        isRestoring || (!restorationSuppressed && recoveryError != nil)
    }
    /// Fence for private UI work, including recovery of the same account.
    public var authenticationRevision: UInt64 { revision }

    public func requireLogin() {
        guard !isAuthenticated, !loginRequested, !isLoggingIn else { return }
        _ = beginOperation()
        errorMessage = nil
        loginRequested = true
    }

    /// An SMS request may finish after the visitor has closed the form. It
    /// must not attach an error or a countdown to a later login presentation.
    public func dismissLogin() {
        guard !isLoggingIn, !isAuthenticated else { return }
        codeRequestID = nil
        isSendingCode = false
        errorMessage = nil
        loginRequested = false
    }

    public func requestSmsCode(phone: String) async -> Bool {
        guard !isSendingCode, !isLoggingIn, !isAuthenticated else { return false }
        guard CampusLogin.isMobile(phone) else {
            errorMessage = "请输入 11 位手机号"; return false
        }
        let requestID = UUID()
        let current = revision
        codeRequestID = requestID
        isSendingCode = true
        errorMessage = nil
        defer {
            if codeRequestID == requestID { isSendingCode = false; codeRequestID = nil }
        }
        do {
            let receipt = try await api.requestSmsCode(phone: phone)
            guard current == revision, codeRequestID == requestID, !Task.isCancelled else { return false }
            guard receipt.sent, receipt.expiresInSeconds > 0 else {
                errorMessage = "验证码未发送，请稍后重试"
                return false
            }
            return true
        } catch {
            guard current == revision, codeRequestID == requestID, !Task.isCancelled else { return false }
            errorMessage = message(error, fallback: "验证码发送失败"); return false
        }
    }

    public func smsLogin(phone: String, code: String, nickname: String? = nil) async {
        await authenticate { try await api.smsLogin(phone: phone, code: code, nickname: nickname) }
    }

    public func login(email: String, password: String) async {
        let account = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !account.isEmpty, !password.isEmpty else { errorMessage = "请输入账号和密码"; return }
        await authenticate { try await api.login(email: account, password: password) }
    }

    private func authenticate(using operation: () async throws -> AuthSession) async {
        guard !isLoggingIn else { return }
        let current = beginOperation()
        recoveryExpectedUserID = nil
        accessWasRejected = false
        isLoggingIn = true
        errorMessage = nil
        defer { if current == revision { isLoggingIn = false } }
        do {
            let result = try await operation()
            try await persist(result, revision: current)
        } catch {
            guard current == revision else { return }
            errorMessage = message(error, fallback: "登录失败，请稍后再试")
        }
    }

    public func restore() async {
        if let recoveryTask { await recoveryTask.value; return }
        guard !isAuthenticated, !isLoggingIn, !loginRequested else { return }
        if restorationSuppressed {
            let current = beginOperation()
            await clearSession(revision: current)
            return
        }
        let current = beginOperation()
        isRestoring = true
        let task = Task { await performRestore(revision: current) }
        recoveryTask = task
        await task.value
    }

    private func recoverAfterUnauthorized(requestRevision: UInt64) async {
        guard requestRevision == revision, let rejected = session else { return }
        // Stop showing private identity before waiting for storage or the network.
        // Keep the verified owner across retryable failures to prevent account drift.
        recoveryExpectedUserID = rejected.user.id
        accessWasRejected = true
        session = nil
        let current = beginOperation()
        isRestoring = true
        let task = Task { await performRestore(revision: current) }
        recoveryTask = task
        await task.value
    }

    private func performRestore(revision current: UInt64) async {
        defer {
            if current == revision { isRestoring = false; recoveryTask = nil }
        }
        do {
            guard let saved = try credentials.load() else { return }
            var verifiedUser: UserProfile?
            if !saved.accessToken.isEmpty, !accessWasRejected {
                do {
                    // A candidate is private to this request until the server validates it.
                    verifiedUser = try await api.me(accessToken: saved.accessToken)
                } catch {
                    guard current == revision else { return }
                    if !isUnauthorized(error) { throw error }
                    // Two legacy entries may already belong to different accounts. Without a
                    // verified owner for access, do not silently switch to the refresh owner.
                    if saved.requiresRefreshValidation, !saved.refreshToken.isEmpty {
                        throw SessionRecoveryFailure.identityMismatch
                    }
                }
            }
            guard current == revision else { return }
            if let expectedUserID = recoveryExpectedUserID, let verifiedUser, verifiedUser.id != expectedUserID {
                throw SessionRecoveryFailure.identityMismatch
            }
            if let user = verifiedUser, !saved.requiresRefreshValidation || saved.refreshToken.isEmpty {
                try await persist(AuthSession(token: saved.accessToken, refreshToken: saved.refreshToken,
                                              expiresInSeconds: 0, user: user), revision: current)
            } else {
                try await refreshSession(saved, expectedUserID: recoveryExpectedUserID ?? verifiedUser?.id, revision: current)
            }
        } catch {
            guard current == revision, !Task.isCancelled else { return }
            recoveryError = message(error, fallback: "暂时无法恢复登录，请重试")
        }
    }

    private func refreshSession(_ saved: SessionCredentials, expectedUserID: Int64?, revision current: UInt64) async throws {
        guard !saved.refreshToken.isEmpty else { await clearSession(revision: current); return }
        do {
            let refreshed = try await api.refresh(refreshToken: saved.refreshToken)
            guard current == revision else { return }
            if let expectedUserID, refreshed.user.id != expectedUserID { throw SessionRecoveryFailure.identityMismatch }
            try await persist(refreshed, revision: current)
        } catch {
            guard current == revision else { return }
            if isUnauthorized(error) { await clearSession(revision: current) } else { throw error }
        }
    }

    public func applyProfile(_ user: UserProfile) {
        guard let current = session, current.user.id == user.id else { return }
        // A school change is a new audience even for the same signed-in student.
        // Invalidate queued writes, including A → B → A, without logging out.
        // Initial setup has no editors and must keep its own session until saved.
        if current.user.schoolId != user.schoolId && current.user.onboardingCompleted != false {
            guard !isLoggingIn, !isRestoring else { return }
            revision &+= 1
            api.advanceAuthenticationRevision(revision, clearToken: false)
        }
        session = AuthSession(token: current.token, refreshToken: current.refreshToken,
                              expiresInSeconds: current.expiresInSeconds, user: user)
    }

    public func completeOnboarding(_ input: OnboardingInput) async throws {
        guard let initial = session else { throw APIError.unauthorized("") }
        let current = revision
        let user = try await api.completeOnboarding(input)
        guard current == revision, session?.user.id == initial.user.id, !Task.isCancelled else { throw CancellationError() }
        guard user.id == initial.user.id, user.onboardingCompleted != false else {
            throw SessionRecoveryFailure.incompleteProfile
        }
        applyProfile(user)
        loginRequested = false
    }

    public func deleteAccount() async -> Bool {
        guard isAuthenticated, !isLoggingIn else { return false }
        let current = beginOperation()
        isLoggingIn = true
        errorMessage = nil
        defer { if current == revision { isLoggingIn = false } }
        do {
            let deleted = try await api.deleteAccount()
            guard current == revision else { return false }
            guard deleted else { errorMessage = "注销未完成，请稍后重试"; return false }
            if let owner = profile?.id, self === AuthStore.shared {
                try? PilotJournal.shared.withdraw(owner: owner)
                try? PrivateNotebook.shared.eraseAccount(owner:owner)
                ComposeDraftStore.shared.clear()
                await MarketDraftStore.shared.erase(owner:owner)
                await ActivityDraftStore.shared.erase(owner:owner)
                try? await DiscussionStorage.shared.eraseAccount(server:AppConfig.apiBaseURL,owner:owner)
                guard current == revision else { return false }
            }
            await clearSession(revision: current)
            guard current == revision else { return false }
            loginRequested = true
            return true
        } catch {
            guard current == revision else { return false }
            errorMessage = message(error, fallback: "注销失败，请稍后再试"); return false
        }
    }

    public func logout() async {
        let saved = session.map { SessionCredentials(accessToken: $0.token, refreshToken: $0.refreshToken) }
            ?? (try? credentials.load())
        let current = beginOperation()
        // F14：明确退出时丢掉本机的发帖草稿；会话失效、恢复失败不算，同一账号再登录还能接着写。
        ComposeDraftStore.shared.clear()
        await clearSession(revision: current)
        // Remote revocation owns the old snapshot and never clears a later login.
        if let saved { await api.logout(accessToken: saved.accessToken, refreshToken: saved.refreshToken) }
    }

    @discardableResult
    private func beginOperation() -> UInt64 {
        revision &+= 1
        api.advanceAuthenticationRevision(revision, clearToken: session == nil)
        recoveryTask?.cancel()
        recoveryTask = nil
        isRestoring = false
        isLoggingIn = false
        recoveryError = nil
        codeRequestID = nil
        isSendingCode = false
        return revision
    }

    private func persist(_ result: AuthSession, revision current: UInt64) async throws {
        guard current == revision else { return }
        try credentials.save(SessionCredentials(accessToken: result.token, refreshToken: result.refreshToken))
        await api.setAccessToken(result.token, revision: current)
        guard current == revision else { return }
        session = result
        recoveryExpectedUserID = nil
        accessWasRejected = false
        restorationSuppressed = false
        errorMessage = nil
        recoveryError = nil
        if result.user.onboardingCompleted != false { loginRequested = false }
    }

    private func clearSession(revision current: UInt64) async {
        guard current == revision else { return }
        restorationSuppressed = true
        session = nil
        recoveryExpectedUserID = nil
        accessWasRejected = false
        api.advanceAuthenticationRevision(current, clearToken: true)
        do { try credentials.clear() }
        catch { recoveryError = message(error, fallback: "登录信息清理失败，请重试") }
    }

    private func isUnauthorized(_ error: Error) -> Bool {
        guard let error = error as? APIError else { return false }
        if case .unauthorized = error { return true }
        return false
    }

    private func message(_ error: Error, fallback: String) -> String {
        (error as? LocalizedError)?.errorDescription ?? fallback
    }
}

private enum SessionRecoveryFailure: LocalizedError {
    case identityMismatch, incompleteProfile
    var errorDescription: String? {
        switch self {
        case .identityMismatch: return "登录信息需要重新确认，请重新登录"
        case .incompleteProfile: return "资料未确认，请重新保存。"
        }
    }
}
