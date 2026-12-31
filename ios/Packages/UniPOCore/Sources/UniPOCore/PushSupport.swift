import Foundation

public extension Notification.Name {
    static let unipoPushToken = Notification.Name("unipo.push.token")
    static let unipoOpenCourse = Notification.Name("unipo.open.course")
    static let unipoOpenConversation = Notification.Name("unipo.open.conversation")
}

public enum PushTokenStore {
    private static let key = "unipo.apns.token"

    public static func clearLegacyToken() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    public static var environment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }
}
