import Foundation
import Testing
@testable import DoctorCore

@Suite struct PerformanceRulesTests {
    private func runRule(_ rule: any SourceRule, on source: String) -> [Finding] {
        SourceAnalyzer.analyzeSnippet(source, rules: [rule]).findings
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("swift-doctor-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // 1. performance/scrollview-eager-list
    @Test func scrollViewEagerListPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct FeedView: View {
            let items: [String]
            var body: some View {
                ScrollView {
                    VStack {
                        ForEach(items, id: \\.self) { Text($0) }
                    }
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct FeedView: View {
            let items: [String]
            var body: some View {
                ScrollView {
                    LazyVStack {
                        ForEach(items, id: \\.self) { Text($0) }
                    }
                }
            }
        }
        """
        #expect(runRule(ScrollViewEagerListRule(), on: bad).count == 1)
        #expect(runRule(ScrollViewEagerListRule(), on: good).isEmpty)
    }

    // 2. performance/foreach-nonconstant-views
    @Test func forEachNonConstantViewsPositiveAndNegative() {
        let badIf = """
        import SwiftUI
        struct ListView: View {
            let items: [Int]
            var body: some View {
                List {
                    ForEach(items, id: \\.self) { item in
                        if item > 0 {
                            Text("\\(item)")
                        }
                    }
                }
            }
        }
        """
        let badAnyView = """
        import SwiftUI
        struct ListView: View {
            let items: [Int]
            var body: some View {
                LazyVStack {
                    ForEach(items, id: \\.self) { item in
                        AnyView(Text("\\(item)"))
                    }
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct ListView: View {
            let items: [Int]
            var body: some View {
                List {
                    ForEach(items.filter { $0 > 0 }, id: \\.self) { item in
                        Text("\\(item)")
                    }
                }
            }
        }
        """
        #expect(runRule(ForEachNonConstantViewsRule(), on: badIf).count == 1)
        #expect(runRule(ForEachNonConstantViewsRule(), on: badAnyView).count == 1)
        #expect(runRule(ForEachNonConstantViewsRule(), on: good).isEmpty)
    }

    // 3. performance/anyview-type-erasure
    @Test func anyViewTypeErasurePositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct BadgeView: View {
            var body: some View {
                AnyView(Text("Hello"))
            }
        }
        """
        let good = """
        import SwiftUI
        struct BadgeView: View {
            var body: some View {
                Group {
                    Text("Hello")
                }
            }
        }
        """
        #expect(runRule(AnyViewTypeErasureRule(), on: bad).count == 1)
        #expect(runRule(AnyViewTypeErasureRule(), on: good).isEmpty)
    }

    // 4. performance/expensive-alloc-in-body
    @Test func expensiveAllocInBodyPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct TimestampView: View {
            let date: Date
            var body: some View {
                let formatter = DateFormatter()
                return Text(formatter.string(from: date))
            }
        }
        """
        let good = """
        import SwiftUI
        struct TimestampView: View {
            static let formatter = DateFormatter()
            let date: Date
            var body: some View {
                Text(Self.formatter.string(from: date))
            }
        }
        """
        #expect(runRule(ExpensiveAllocInBodyRule(), on: bad).count == 1)
        #expect(runRule(ExpensiveAllocInBodyRule(), on: good).isEmpty)
    }

    // 5. performance/geometry-reader-overuse
    @Test func geometryReaderOverusePositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct FeedRow: View {
            let items: [String]
            var body: some View {
                List {
                    ForEach(items, id: \\.self) { item in
                        GeometryReader { proxy in
                            Text(item).frame(width: proxy.size.width)
                        }
                    }
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct SmallProbe: View {
            var body: some View {
                Text("Hi").background {
                    GeometryReader { proxy in
                        Color.clear
                    }
                }
            }
        }
        """
        #expect(runRule(GeometryReaderOveruseRule(), on: bad).count == 1)
        #expect(runRule(GeometryReaderOveruseRule(), on: good).isEmpty)
    }

    // 6. performance/main-thread-sync-io
    @Test func mainThreadSyncIOPositiveAndNegative() {
        let bad = """
        import Foundation
        @MainActor
        final class AvatarLoader {
            func load(from url: URL) throws -> Data {
                try Data(contentsOf: url)
            }
        }
        """
        let good = """
        import Foundation
        @MainActor
        final class AvatarLoader {
            func load(from url: URL) async throws -> Data {
                let (data, _) = try await URLSession.shared.data(from: url)
                return data
            }
            func loadBundled() throws -> Data {
                try Data(contentsOf: Bundle.main.url(forResource: "seed", withExtension: "json")!)
            }
        }
        """
        #expect(runRule(MainThreadSyncIORule(), on: bad).count == 1)
        #expect(runRule(MainThreadSyncIORule(), on: good).isEmpty)
    }

    // 7. performance/legacy-image-context
    @Test func legacyImageContextPositiveAndNegative() {
        let bad = """
        import UIKit
        func render(_ size: CGSize) -> UIImage? {
            UIGraphicsBeginImageContextWithOptions(size, false, 0)
            let img = UIGraphicsGetImageFromCurrentImageContext()
            UIGraphicsEndImageContext()
            return img
        }
        """
        let good = """
        import UIKit
        func render(_ size: CGSize) -> UIImage {
            UIGraphicsImageRenderer(size: size).image { _ in }
        }
        """
        #expect(runRule(LegacyImageContextRule(), on: bad).count == 1)
        #expect(runRule(LegacyImageContextRule(), on: good).isEmpty)
    }

    // 8. performance/excessive-dynamic-frameworks
    @Test func excessiveDynamicFrameworksPositiveAndNegative() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var modules = [ModuleID: Module]()
        var dynamicSet = Set<ModuleID>()
        var deps = [ModuleDependency]()
        for i in 1...8 {
            let id = ModuleID.project("Dyn\(i)")
            modules[id] = Module(id: id, origin: .project, kind: .framework)
            dynamicSet.insert(id)
            deps.append(ModuleDependency(module: id))
        }
        let appID = ModuleID.project("App")
        modules[appID] = Module(id: appID, origin: .project, kind: .application, dependencies: deps)
        let scheme = SchemeDescription(name: "App", targets: [appID])
        let badModel = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: modules,
            schemes: [scheme],
            packages: [],
            pins: [],
            missingPackages: [],
            diagnostics: [],
            dynamicModules: dynamicSet
        )
        let badOut = ExcessiveDynamicFrameworksRule().run(context: RuleContext(
            model: badModel,
            summary: ScopeSummary(model: badModel, scope: try badModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(badOut.findings.count == 1)

        // When shared with an app extension, those dynamic frameworks are justified -> no finding.
        var sharedModules = modules
        let extID = ModuleID.project("Widget")
        sharedModules[extID] = Module(id: extID, origin: .project, kind: .appExtension, dependencies: deps)
        let goodModel = BuildModel(
            root: dir.path,
            project: badModel.project,
            modules: sharedModules,
            schemes: [scheme],
            packages: [],
            pins: [],
            missingPackages: [],
            diagnostics: [],
            dynamicModules: dynamicSet
        )
        let goodOut = ExcessiveDynamicFrameworksRule().run(context: RuleContext(
            model: goodModel,
            summary: ScopeSummary(model: goodModel, scope: try goodModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(goodOut.findings.isEmpty)
    }

    // 9. performance/unthinned-loose-assets
    @Test func unthinnedLooseAssetsPositiveAndNegative() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let loosePNG = dir.appendingPathComponent("Resources/hero.png")
        try FileManager.default.createDirectory(at: loosePNG.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 80_000).write(to: loosePNG)

        let catalogPNG = dir.appendingPathComponent("Assets.xcassets/hero.imageset/hero.png")
        try FileManager.default.createDirectory(at: catalogPNG.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 80_000).write(to: catalogPNG)

        let appID = ModuleID.project("App")
        let badModel = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [appID: Module(id: appID, origin: .project, kind: .application, resources: [loosePNG.path])],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let badOut = UnthinnedLooseAssetsRule().run(context: RuleContext(
            model: badModel,
            summary: ScopeSummary(model: badModel, scope: try badModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(badOut.findings.count == 1)

        let goodModel = BuildModel(
            root: dir.path,
            project: badModel.project,
            modules: [appID: Module(id: appID, origin: .project, kind: .application, resources: [catalogPNG.path])],
            schemes: badModel.schemes,
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let goodOut = UnthinnedLooseAssetsRule().run(context: RuleContext(
            model: goodModel,
            summary: ScopeSummary(model: goodModel, scope: try goodModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(goodOut.findings.isEmpty)
    }

    // 10. performance/release-size-settings
    @Test func releaseSizeSettingsPositiveAndNegative() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let objcFile = dir.appendingPathComponent("Legacy.m")
        try "+ (void)load { /* swizzle */ }\n".write(to: objcFile, atomically: true, encoding: .utf8)

        let appID = ModuleID.project("App")
        let badModel = BuildModel(
            root: dir.path,
            project: ProjectSource(kind: .xcodegen, path: "\(dir.path)/project.yml", name: "App", files: []),
            modules: [
                appID: Module(
                    id: appID,
                    origin: .project,
                    kind: .application,
                    sources: [SourceFile(path: objcFile.path, language: .cFamily)],
                    releaseBuildSettings: [
                        "DEAD_CODE_STRIPPING": "NO",
                        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
                    ]
                ),
            ],
            schemes: [SchemeDescription(name: "App", targets: [appID])],
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let badOut = ReleaseSizeSettingsRule().run(context: RuleContext(
            model: badModel,
            summary: ScopeSummary(model: badModel, scope: try badModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(badOut.findings.count == 3)

        let goodModel = BuildModel(
            root: dir.path,
            project: badModel.project,
            modules: [
                appID: Module(
                    id: appID,
                    origin: .project,
                    kind: .application,
                    releaseBuildSettings: [
                        "DEAD_CODE_STRIPPING": "YES",
                        "STRIP_INSTALLED_PRODUCT": "YES",
                        "SWIFT_COMPILATION_MODE": "wholemodule",
                        "SWIFT_OPTIMIZATION_LEVEL": "-Osize",
                    ]
                ),
            ],
            schemes: badModel.schemes,
            packages: [], pins: [], missingPackages: [], diagnostics: []
        )
        let goodOut = ReleaseSizeSettingsRule().run(context: RuleContext(
            model: goodModel,
            summary: ScopeSummary(model: goodModel, scope: try goodModel.scope(scheme: "App")),
            config: .defaultConfig
        ))
        #expect(goodOut.findings.isEmpty)
    }

    // 11. performance/inefficient-collection-chain
    @Test func inefficientCollectionChainPositiveAndNegative() {
        let bad = """
        func work(_ nums: [Int]) {
            _ = nums.sorted().first
            _ = nums.filter { $0 > 5 }.first
            _ = nums.filter { $0 > 5 }.count
            _ = nums.filter { $0 > 5 }.isEmpty
            _ = nums.first(where: { $0 > 5 }) != nil
            _ = nums.map { [$0, $0] }.reduce([], +)
        }
        """
        let good = """
        func work(_ nums: [Int]) {
            _ = nums.min()
            _ = nums.first { $0 > 5 }
            _ = nums.count { $0 > 5 }
            _ = !nums.contains { $0 > 5 }
            _ = nums.flatMap { [$0, $0] }
        }
        """
        #expect(runRule(InefficientCollectionChainRule(), on: bad).count == 6)
        #expect(runRule(InefficientCollectionChainRule(), on: good).isEmpty)
    }

    // 12. performance/await-in-loop
    @Test func awaitInLoopPositiveAndNegative() {
        let bad = """
        func fetchAll(_ ids: [String]) async throws -> [String] {
            var results = [String]()
            for id in ids {
                let item = try await fetch(id)
                results.append(item)
            }
            return results
        }
        """
        let good = """
        func consume(_ stream: AsyncStream<Int>) async {
            for await value in stream {
                print(value)
            }
        }
        """
        #expect(runRule(AwaitInLoopRule(), on: bad).count == 1)
        #expect(runRule(AwaitInLoopRule(), on: good).isEmpty)
    }
}
