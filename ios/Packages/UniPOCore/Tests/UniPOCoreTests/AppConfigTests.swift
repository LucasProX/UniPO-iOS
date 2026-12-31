import XCTest
@testable import UniPOCore

final class AppConfigTests: XCTestCase {
    func testPushRegistrationUsesBuildEnvironment() {
        #if DEBUG
        XCTAssertEqual(PushTokenStore.environment, "sandbox")
        #else
        XCTAssertEqual(PushTokenStore.environment, "production")
        #endif
    }

    func testReleaseEndpointRequiresHttpsDnsAndVersionedBase() {
        XCTAssertNotNil(AppConfig.releaseURL("https://api.school.edu.cn/api/v1"))
        for raw in ["http://api.school.edu.cn/api/v1", "https://127.0.0.1/api/v1", "https://[::1]/api/v1",
                    "https://localhost/api/v1", "https://a.test/api/v1", "https://user@host.cn/api/v1",
                    "https://host.cn/api/v1?x=y", "https://host.cn/api/v2", "https://host.cn:18081/api/v1"] {
            XCTAssertNil(AppConfig.releaseURL(raw))
        }
    }

    func testPasswordLoginRequiresOptInAndValidReleaseConfiguration() {
        let release = "https://api.school.edu.cn/api/v1"
        for flag in [nil, "NO", "true", "$(UNIPO_PASSWORD_LOGIN)"] {
            XCTAssertFalse(AppConfig.permitsPasswordLogin(flag, endpoint: release))
        }
        for endpoint in [nil, "http://api.school.edu.cn/api/v1", "https://configuration.invalid/api/v1",
                         "https://127.0.0.1/api/v1", "https://api.school.edu.cn/api/v2"] {
            XCTAssertFalse(AppConfig.permitsPasswordLogin("YES", endpoint: endpoint))
        }
        XCTAssertTrue(AppConfig.permitsPasswordLogin("YES", endpoint: release))
        #if DEBUG
        XCTAssertFalse(AppConfig.passwordLoginAvailable)
        #endif
    }

    func testProductionAndTunnelCredentialsAreIsolated() {
        let production = URL(string: "http://192.0.2.10/api/v1")!
        let test = URL(string: "http://127.0.0.1:18081/api/v1")!
        XCTAssertNotEqual(AppConfig.credentialService(for: production), AppConfig.credentialService(for: test))
    }

    func testDistinctTunnelPortsDoNotShareCredentials() {
        let first = URL(string: "http://127.0.0.1:18081/api/v1")!
        let second = URL(string: "http://127.0.0.1:8080/api/v1")!
        XCTAssertNotEqual(AppConfig.credentialService(for: first), AppConfig.credentialService(for: second))
    }

    func testTrailingSlashDoesNotCreateAnotherCredentialStore() {
        let base = URL(string: "http://127.0.0.1:18081/api/v1")!
        XCTAssertEqual(AppConfig.credentialService(for: base), AppConfig.credentialService(for: base.appendingPathComponent("")))
    }
}
