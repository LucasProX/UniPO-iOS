import SwiftUI
import UniPOCore
import UniPOFeatures

/// Launch the app's real views without push registration or access to the app's credentials.
@main
struct GuestHost: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if Bundle.main.bundleIdentifier == "com.unipo.uitests.guest",
               AppConfig.apiBaseURL.absoluteString == "http://127.0.0.1:1/api/v1" {
                if ProcessInfo.processInfo.arguments.contains("-UniPOGuestFixtures") && !SimulatorSample.guestFixtures {
                    Text("访客测试环境未隔离，停止启动")
                } else if SimulatorSample.requested {
                    if SimulatorSample.current != nil {
                        CampusSampleGallery().environment(AuthStore.shared)
                            .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-UniPOSampleDark") ? .dark : .light)
                            .dynamicTypeSize(ProcessInfo.processInfo.arguments.contains("-UniPOSampleLarge") ? .accessibility1 : .large)
                    } else {
                        Text("校园样例未就绪，停止启动")
                    }
                } else {
                    GuestRoot().environment(AuthStore.shared)
                }
            } else {
                Text("访客测试环境未隔离，停止启动")
            }
            #else
            Text("仅支持 Debug 模拟器访客测试")
            #endif
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct GuestRoot: View {
    @Environment(AuthStore.self) private var auth

    var body: some View {
        if auth.isRestoring {
            ProgressView()
        } else if auth.isAuthenticated || auth.isSessionRecoveryPending || auth.loginRequested {
            Text("访客测试环境未隔离，停止启动")
        } else if SimulatorSample.guestFixtures {
            VStack(spacing: 0) {
                Text("青岚大学 · 本机样例 · 访客")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 5)
                    .accessibilityIdentifier("guest.fixture")
                RootView().dynamicTypeSize(...DynamicTypeSize.accessibility3)
            }
        } else {
            RootView().dynamicTypeSize(...DynamicTypeSize.accessibility3)
        }
    }
}
#endif
