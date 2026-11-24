import Foundation
import Testing
@testable import DoctorCore

@Suite struct ArchitectureRulesTests {
    private func runRule(
        _ rule: any SourceRule,
        on source: String,
        iosTarget: Double? = 17.0
    ) -> [Finding] {
        SourceAnalyzer.analyzeSnippet(source, rules: [rule], deploymentTargetIOS: iosTarget).findings
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-arch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // 24. architecture/unused-dependency
    @Test func unusedDependencyPositiveAndNegative() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let appFile = dir.appendingPathComponent("App/Main.swift")
        let usedFile = dir.appendingPathComponent("UsedKit/Used.swift")
        let unusedFile = dir.appendingPathComponent("UnusedKit/Unused.swift")
        for f in [appFile, usedFile, unusedFile] {
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try "import UsedKit\nlet x = 1\n".write(to: appFile, atomically: true, encoding: .utf8)
        try "public let used = 1\n".write(to: usedFile, atomically: true, encoding: .utf8)
        try "public let unused = 1\n".write(to: unusedFile, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let usedID = ModuleID.project("UsedKit")
        let unusedID = ModuleID.project("UnusedKit")
        let model = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [
                appID: Module(
                    id: appID,
                    origin: .project,
                    kind: .application,
                    sources: [SourceFile(path: appFile.path, language: .swift)],
                    dependencies: [ModuleDependency(module: usedID), ModuleDependency(module: unusedID)]
                ),
                usedID: Module(id: usedID, origin: .project, kind: .framework, sources: [SourceFile(path: usedFile.path, language: .swift)]),
                unusedID: Module(id: unusedID, origin: .project, kind: .framework, sources: [SourceFile(path: unusedFile.path, language: .swift)]),
            ],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let out = UnusedDependencyRule().run(context: RuleContext(
            model: model,
            summary: ScopeSummary(model: model, scope: try model.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(out.findings.count == 1)
        #expect(out.findings[0].id.contains("unusedkit"))
    }

    // 25. architecture/orphaned-source-file
    @Test func orphanedSourceFilePositiveAndNegative() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let activeFile = dir.appendingPathComponent("App/Active.swift")
        let orphanFile = dir.appendingPathComponent("App/StaleOrphan.swift")
        try FileManager.default.createDirectory(at: activeFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "let a = 1\n".write(to: activeFile, atomically: true, encoding: .utf8)
        try "let stale = 2\n".write(to: orphanFile, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let badModel = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [
                appID: Module(id: appID, origin: .project, kind: .application, sources: [SourceFile(path: activeFile.path, language: .swift)]),
            ],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let badOut = OrphanedSourceFileRule().run(context: RuleContext(
            model: badModel,
            summary: ScopeSummary(model: badModel, scope: try badModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(badOut.findings.count == 1)
        #expect(badOut.findings[0].locations.contains("App/StaleOrphan.swift"))

        let goodModel = BuildModel(
            root: dir.path,
            project: badModel.project,
            modules: [
                appID: Module(id: appID, origin: .project, kind: .application, sources: [
                    SourceFile(path: activeFile.path, language: .swift),
                    SourceFile(path: orphanFile.path, language: .swift),
                ]),
            ],
            schemes: badModel.schemes,
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let goodOut = OrphanedSourceFileRule().run(context: RuleContext(
            model: goodModel,
            summary: ScopeSummary(model: goodModel, scope: try goodModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(goodOut.findings.isEmpty)
    }

    // 26. architecture/exported-import
    @Test func exportedImportPositiveAndNegative() {
        let bad = """
        @_exported import Foundation
        public struct Wrapper {}
        """
        let good = """
        import Foundation
        public struct Wrapper {}
        """
        #expect(runRule(ExportedImportRule(), on: bad).count == 1)
        #expect(runRule(ExportedImportRule(), on: good).isEmpty)
    }

    // 27. architecture/giant-view-or-function
    @Test func giantViewOrFunctionPositiveAndNegative() {
        let bodyLines = (0..<130).map { "            Text(\"Line \($0)\")" }.joined(separator: "\n")
        let giantView = """
        import SwiftUI
        struct HugeView: View {
            var body: some View {
                VStack {
        \(bodyLines)
                }
            }
        }
        """
        let complexFunc = """
        func decide(_ a: Int, _ b: Int) -> Int {
            if a == 1 || b == 1 { return 1 }
            if a == 2 && b == 2 { return 2 }
            if a == 3 || b == 3 { return 3 }
            if a == 4 && b == 4 { return 4 }
            if a == 5 || b == 5 { return 5 }
            if a == 6 && b == 6 { return 6 }
            if a == 7 || b == 7 { return 7 }
            if a == 8 && b == 8 { return 8 }
            return 0
        }
        """
        let good = """
        import SwiftUI
        struct SmallView: View {
            var body: some View { Text("OK") }
        }
        func simple(_ a: Int) -> Int { a + 1 }
        """
        #expect(runRule(GiantViewOrFunctionRule(), on: giantView).count == 1)
        #expect(runRule(GiantViewOrFunctionRule(), on: complexFunc).count == 1)
        #expect(runRule(GiantViewOrFunctionRule(), on: good).isEmpty)
    }

    // 28. architecture/global-mutable-state
    @Test func globalMutableStatePositiveAndNegative() {
        let bad = """
        var globalCounter = 0
        enum AppConfig {
            static var currentEnv = "prod"
        }
        """
        let good = """
        let immutableConstant = 42
        @MainActor
        enum UIState {
            static var theme = "dark"
        }
        actor CounterStore {
            var count = 0
        }
        """
        #expect(runRule(GlobalMutableStateRule(), on: bad).count == 2)
        #expect(runRule(GlobalMutableStateRule(), on: good).isEmpty)
    }

    // 29. architecture/deprecated-apple-api
    @Test func deprecatedAppleAPIPositiveAndNegative() {
        let bad = """
        import SwiftUI
        import UIKit
        struct LegacyScreen: View {
            var body: some View {
                NavigationView { Text("Hi") }
            }
        }
        struct LegacyScreen_Previews: PreviewProvider {
            static var previews: some View { LegacyScreen() }
        }
        let width = UIScreen.main.bounds.width
        let win = UIApplication.shared.keyWindow
        let web = UIWebView()
        """
        let good = """
        import SwiftUI
        import WebKit
        struct ModernScreen: View {
            var body: some View {
                NavigationStack { Text("Hi") }
            }
        }
        #Preview { ModernScreen() }
        let web = WKWebView()
        """
        #expect(runRule(DeprecatedAppleAPIRule(), on: bad, iosTarget: 17.0).count == 5)
        // PreviewProvider should NOT fire on iOS 16 targets.
        let ios16Preview = """
        import SwiftUI
        struct Legacy_Previews: PreviewProvider {
            static var previews: some View { Text("Hi") }
        }
        """
        #expect(runRule(DeprecatedAppleAPIRule(), on: ios16Preview, iosTarget: 16.0).isEmpty)
        #expect(runRule(DeprecatedAppleAPIRule(), on: good, iosTarget: 17.0).isEmpty)
    }
}
