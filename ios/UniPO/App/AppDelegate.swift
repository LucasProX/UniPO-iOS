import UIKit
import UserNotifications
import UniPOCore

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // 由已登录用户在设置里决定是否开启。每次启动都向系统重新取值，不复用旧安装的缓存。
        PushTokenStore.clearLegacyToken()
        return true
    }

    @MainActor func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                                options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let shortcut = options.shortcutItem { CourseShortcut.shared.receive(shortcut.type) }
        let config = UISceneConfiguration(name:nil,sessionRole:session.role)
        config.delegateClass = CampusSceneActions.self
        return config
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        NotificationCenter.default.post(name: .unipoPushToken, object: token)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // 模拟器/无证书时正常失败，不打断 App。
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .badge]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        guard let notice = LaunchNotice(identifier: request.identifier, info: request.content.userInfo) else { return }
        await MainActor.run {
            let auth = AuthStore.shared
            guard !auth.loginRequested else { return }
            LaunchNoticeInbox.shared.receive(notice, viewer: auth.profile?.id, recovering: auth.isSessionRecoveryPending)
        }
    }
}

@MainActor final class CampusSceneActions: NSObject, UIWindowSceneDelegate {
    // A SwiftUI overlay on RootView sits *behind* sheets and full-screen
    // covers. Obscure each app window in this scene before the app switcher
    // snapshots it. Never create another key window or change input focus.
    private var covers: [UIView] = []

    func sceneWillResignActive(_ scene: UIScene) { cover(scene) }
    func sceneDidEnterBackground(_ scene: UIScene) { cover(scene) }
    func sceneDidBecomeActive(_ scene: UIScene) { reveal() }
    func sceneDidDisconnect(_ scene: UIScene) { reveal() }

    private func cover(_ scene: UIScene) {
        guard let scene = scene as? UIWindowScene else { return }
        for window in scene.windows where !window.isHidden && window.windowLevel == .normal && window.rootViewController != nil {
            if let existing = covers.first(where: { $0.superview === window }) {
                window.bringSubviewToFront(existing)
                continue
            }
            let cover = UIView(frame:window.bounds)
            cover.backgroundColor = .systemBackground
            cover.autoresizingMask = [.flexibleWidth,.flexibleHeight]
            cover.isUserInteractionEnabled = false
            cover.accessibilityElementsHidden = true
            window.addSubview(cover)
            covers.append(cover)
        }
    }

    private func reveal() {
        for cover in covers { cover.removeFromSuperview() }
        covers.removeAll()
    }

    func windowScene(_ windowScene:UIWindowScene, performActionFor item:UIApplicationShortcutItem,
                     completionHandler:@escaping (Bool) -> Void) {
        completionHandler(CourseShortcut.shared.receive(item.type))
    }
}
