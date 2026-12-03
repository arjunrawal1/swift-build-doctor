import Foundation
import Testing
@testable import DoctorCore

@Suite struct SecurityRulesTests {
    private func runRule(_ rule: any SourceRule, on source: String) -> [Finding] {
        SourceAnalyzer.analyzeSnippet(source, rules: [rule]).findings
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-sec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // 30. security/hardcoded-secret
    @Test func hardcodedSecretPositiveAndNegative() {
        let fakeAWS = "AKIA" + "IOSFODNN7REALKEY"
        let fakeStripe = "sk_" + "live_51H8x9Kq2mNpQ7rStUvWxYz"
        let bad = """
        let awsKey = "\(fakeAWS)"
        let stripe = "\(fakeStripe)"
        let clientSecret = "x9K2mPq7R4tV8wZ1bN6cJ3fH5gL0dS2q"
        """
        let good = """
        let apiKey = "YOUR_API_KEY_PLACEHOLDER"
        let endpoint = "https://api.example.com/v1/tokens"
        let passwordTitle = "Enter password"
        """
        #expect(runRule(HardcodedSecretRule(), on: bad).count == 3)
        #expect(runRule(HardcodedSecretRule(), on: good).isEmpty)
    }

    @Test func hardcodedSecretAllowsPublicClientSDKKeys() {
        let publicSDKKeys = """
        let rcIOSApiKey = "appl_AbCdEfGhIjKlMnOpQrStUvWx"
        let rcAndroidApiKey = "goog_AbCdEfGhIjKlMnOpQrStUvWx"
        let rcAmazonApiKey = "amzn_AbCdEfGhIjKlMnOpQrStUvWx"
        let intercomApiKey = "ios_sdk-1a2b3c4d5e6f7g8h9i0j"
        let statsigApiKey = "client-AbCdEf1234567890GhIjKlMnOpQr"
        let stripePublishableKey = "pk_live_51AbCdEfGhIjKlMnOpQrStUvWx"
        let stripeTestPublishableKey = "pk_test_51AbCdEfGhIjKlMnOpQrStUvWx"
        let posthogApiKey = "phc_AbCdEfGhIjKlMnOpQrStUvWxYz123456"
        """
        #expect(runRule(HardcodedSecretRule(), on: publicSDKKeys).isEmpty)

        let fakeAWS = "AKIA" + "IOSFODNN7REALKEY"
        let fakeStripeSecret = "sk_" + "live_51H8x9Kq2mNpQ7rStUvWxYz"
        let fakeGitHub = "ghp_" + "1234567890abcdefABCDEF1234567890abcd"
        let realSecrets = """
        let awsKey = "\(fakeAWS)"
        let stripeSecret = "\(fakeStripeSecret)"
        let githubToken = "\(fakeGitHub)"
        let signingKey = "m9P2kQ7xR4vT8nZ1bN6cJ3fH5gL0dS2qW8yU"
        """
        let findings = runRule(HardcodedSecretRule(), on: realSecrets)
        #expect(findings.count == 4)
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    // 31. security/sensitive-data-in-userdefaults
    @Test func sensitiveDataInUserDefaultsPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct AuthView: View {
            @AppStorage("authToken") var token: String = ""
            var body: some View { Text("Auth") }
            func save(_ jwt: String) {
                UserDefaults.standard.set(jwt, forKey: "user_jwt")
            }
        }
        """
        let good = """
        import SwiftUI
        struct SettingsView: View {
            @AppStorage("preferredTheme") var theme: String = "system"
            @AppStorage("hasSeenPasswordBanner") var seen: Bool = false
            var body: some View { Text("Settings") }
            func save() {
                UserDefaults.standard.set("dark", forKey: "theme")
                UserDefaults.standard.set(true, forKey: "sessionActive")
            }
        }
        """
        #expect(runRule(SensitiveDataInUserDefaultsRule(), on: bad).count == 2)
        #expect(runRule(SensitiveDataInUserDefaultsRule(), on: good).isEmpty)
    }

    // 32. security/weak-keychain-accessibility
    @Test func weakKeychainAccessibilityPositiveAndNegative() {
        let bad = """
        import Security
        let query: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAlwaysThisDeviceOnly
        ]
        """
        let good = """
        import Security
        let query: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        """
        #expect(runRule(WeakKeychainAccessibilityRule(), on: bad).count == 1)
        #expect(runRule(WeakKeychainAccessibilityRule(), on: good).isEmpty)
    }

    // 33. security/ats-arbitrary-loads
    @Test func atsArbitraryLoadsPositiveAndNegative() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let badPlist = dir.appendingPathComponent("BadInfo.plist")
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>NSAppTransportSecurity</key>
            <dict>
                <key>NSAllowsArbitraryLoads</key>
                <true/>
                <key>NSExceptionDomains</key>
                <dict>
                    <key>legacy.example.com</key>
                    <dict>
                        <key>NSExceptionMinimumTLSVersion</key>
                        <string>TLSv1.0</string>
                    </dict>
                </dict>
            </dict>
        </dict>
        </plist>
        """.write(to: badPlist, atomically: true, encoding: .utf8)

        let goodPlist = dir.appendingPathComponent("GoodInfo.plist")
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>NSAppTransportSecurity</key>
            <dict>
                <key>NSAllowsArbitraryLoads</key>
                <false/>
            </dict>
        </dict>
        </plist>
        """.write(to: goodPlist, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let badModel = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [appID: Module(id: appID, origin: .project, kind: .application, infoPlistPath: badPlist.path)],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let badOut = ATSArbitraryLoadsRule().run(context: RuleContext(
            model: badModel,
            summary: ScopeSummary(model: badModel, scope: try badModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(badOut.findings.count == 2)

        let goodModel = BuildModel(
            root: dir.path,
            project: badModel.project,
            modules: [appID: Module(id: appID, origin: .project, kind: .application, infoPlistPath: goodPlist.path)],
            schemes: badModel.schemes,
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let goodOut = ATSArbitraryLoadsRule().run(context: RuleContext(
            model: goodModel,
            summary: ScopeSummary(model: goodModel, scope: try goodModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(goodOut.findings.isEmpty)
    }

    // 34. security/insecure-crypto
    @Test func insecureCryptoPositiveAndNegative() {
        let bad = """
        import CryptoKit
        func hash(_ data: Data) {
            _ = Insecure.MD5.hash(data: data)
            _ = Insecure.SHA1.hash(data: data)
            _ = kCCOptionECBMode
        }
        """
        let good = """
        import CryptoKit
        func hash(_ data: Data) {
            _ = SHA256.hash(data: data)
        }
        """
        #expect(runRule(InsecureCryptoRule(), on: bad).count == 3)
        #expect(runRule(InsecureCryptoRule(), on: good).isEmpty)
    }

    // 35. security/sql-string-interpolation
    @Test func sqlStringInterpolationPositiveAndNegative() {
        let bad = """
        func findUser(_ db: Database, name: String) throws {
            try db.execute(sql: "SELECT * FROM users WHERE name = '\\(name)'")
            let q = "DELETE FROM users WHERE name = '\\(name)'"
            sqlite3_exec(nil, q, nil, nil, nil)
        }
        """
        let good = """
        func findUser(_ db: Database, name: String) throws {
            try db.execute(sql: "SELECT * FROM users WHERE name = ?", arguments: [name])
        }
        """
        #expect(runRule(SQLStringInterpolationRule(), on: bad).count == 2)
        #expect(runRule(SQLStringInterpolationRule(), on: good).isEmpty)
    }

    // 36. security/unsafe-webview-or-tls
    @Test func unsafeWebViewOrTLSPositiveAndNegative() {
        let bad = """
        import WebKit
        final class Bridge: NSObject, WKScriptMessageHandler, URLSessionDelegate {
            func setup(_ webView: WKWebView) {
                webView.isInspectable = true
                _ = URL(string: "javascript:alert(1)")
            }
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                handle(message.body)
            }
            func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
                completionHandler(.useCredential, URLCredential(trust: challenge.protectionSpace.serverTrust!))
            }
        }
        """
        let good = """
        import WebKit
        final class SafeBridge: NSObject, WKScriptMessageHandler {
            let blockedSchemes = ["javascript:", "data:", "vbscript:"]
            func isAllowed(_ url: String) -> Bool {
                !url.lowercased().hasPrefix("javascript:")
            }
            func setup(_ webView: WKWebView) {
                #if DEBUG
                webView.isInspectable = true
                #endif
            }
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.host == "example.com" else { return }
                handle(message.body)
            }
        }
        """
        #expect(runRule(UnsafeWebViewOrTLSRule(), on: bad).count == 4)
        #expect(runRule(UnsafeWebViewOrTLSRule(), on: good).isEmpty)

        let concatBad = """
        func build(_ payload: String) -> String {
            "javascript:" + payload
        }
        """
        #expect(runRule(UnsafeWebViewOrTLSRule(), on: concatBad).count == 1)
    }

    // 37. security/missing-privacy-manifest
    @Test func missingPrivacyManifestPositiveAndNegative() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let src = dir.appendingPathComponent("App/Prefs.swift")
        try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "import Foundation\nlet v = UserDefaults.standard.string(forKey: \"theme\")\n".write(to: src, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let badModel = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [appID: Module(id: appID, origin: .project, kind: .application, platform: "ios", sources: [SourceFile(path: src.path, language: .swift)])],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let badOut = MissingPrivacyManifestRule().run(context: RuleContext(
            model: badModel,
            summary: ScopeSummary(model: badModel, scope: try badModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(badOut.findings.count == 1)

        // Add matching PrivacyInfo.xcprivacy -> finding disappears.
        let manifest = dir.appendingPathComponent("App/PrivacyInfo.xcprivacy")
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>NSPrivacyAccessedAPITypes</key>
            <array>
                <dict>
                    <key>NSPrivacyAccessedAPIType</key>
                    <string>NSPrivacyAccessedAPICategoryUserDefaults</string>
                    <key>NSPrivacyAccessedAPITypeReasons</key>
                    <array><string>CA92.1</string></array>
                </dict>
            </array>
        </dict>
        </plist>
        """.write(to: manifest, atomically: true, encoding: .utf8)

        let goodModel = BuildModel(
            root: dir.path,
            project: badModel.project,
            modules: [appID: Module(id: appID, origin: .project, kind: .application, platform: "ios", sources: [SourceFile(path: src.path, language: .swift)], resources: [manifest.path])],
            schemes: badModel.schemes,
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let goodOut = MissingPrivacyManifestRule().run(context: RuleContext(
            model: goodModel,
            summary: ScopeSummary(model: goodModel, scope: try goodModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(goodOut.findings.isEmpty)
    }
}
