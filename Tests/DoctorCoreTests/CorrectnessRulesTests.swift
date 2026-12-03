import Foundation
import Testing
@testable import DoctorCore

@Suite struct CorrectnessRulesTests {
    private func runRule(_ rule: any SourceRule, on source: String, context: FileContext = .production) -> [Finding] {
        SourceAnalyzer.analyzeSnippet(source, fileContext: context, rules: [rule]).findings
    }

    // 13. correctness/observed-object-inline-init
    @Test func observedObjectInlineInitPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct ProfileView: View {
            @ObservedObject var viewModel = ProfileViewModel()
            var body: some View { Text("Profile") }
        }
        """
        let good = """
        import SwiftUI
        struct ProfileView: View {
            @StateObject var viewModel = ProfileViewModel()
            @ObservedObject var parentModel: ParentModel
            var body: some View { Text("Profile") }
        }
        """
        #expect(runRule(ObservedObjectInlineInitRule(), on: bad).count == 1)
        #expect(runRule(ObservedObjectInlineInitRule(), on: good).isEmpty)
    }

    // 14. correctness/foreach-unstable-id
    @Test func forEachUnstableIDPositiveAndNegative() {
        let badOffset = """
        import SwiftUI
        struct RowsView: View {
            let items: [String]
            var body: some View {
                ForEach(Array(items.enumerated()), id: \\.offset) { _, item in
                    Text(item)
                }
            }
        }
        """
        let badUUID = """
        import SwiftUI
        struct RowsView: View {
            let items: [String]
            var body: some View {
                ForEach(items, id: \\.self) { item in
                    Text(item).id(UUID())
                }
            }
        }
        """
        let good = """
        import SwiftUI
        struct RowsView: View {
            let items: [RowItem]
            var body: some View {
                ForEach(items) { item in
                    Text(item.title)
                }
            }
        }
        """
        #expect(runRule(ForEachUnstableIDRule(), on: badOffset).count == 1)
        #expect(runRule(ForEachUnstableIDRule(), on: badUUID).count == 1)
        #expect(runRule(ForEachUnstableIDRule(), on: good).isEmpty)
    }

    @Test func forEachUnstableIDSeverityCalibration() {
        let staticReadOnly = """
        import SwiftUI
        struct BadgeStrip: View {
            let labels: [String]
            var body: some View {
                HStack {
                    ForEach(labels.indices, id: \\.self) { idx in
                        Text(labels[idx])
                            .padding(.horizontal, 8)
                    }
                    ForEach(Array(labels.enumerated()), id: \\.offset) { _, label in
                        Text(label)
                    }
                }
            }
        }
        """
        let staticFindings = runRule(ForEachUnstableIDRule(), on: staticReadOnly)
        #expect(staticFindings.count == 2)
        #expect(staticFindings.allSatisfy { $0.severity == .warn })

        let dynamicStateful = """
        import SwiftUI
        struct EditableList: View {
            @State private var names: [String] = []
            @State private var flags: [Bool] = []
            var body: some View {
                VStack {
                    ForEach(names.indices, id: \\.self) { idx in
                        TextField("Name", text: $names[idx])
                    }
                    ForEach(Array(flags.enumerated()), id: \\.offset) { idx, _ in
                        Toggle("Enabled", isOn: $flags[idx])
                    }
                    ForEach(names.indices, id: \\.self) { idx in
                        Text(names[idx])
                    }
                    .onDelete { offsets in
                        names.remove(atOffsets: offsets)
                    }
                    ForEach(Array(names.enumerated()), id: \\.offset) { idx, name in
                        Button(name) {
                            withAnimation {
                                names.remove(at: idx)
                            }
                        }
                    }
                }
            }
        }
        """
        let dynamicFindings = runRule(ForEachUnstableIDRule(), on: dynamicStateful)
        #expect(dynamicFindings.count == 4)
        #expect(dynamicFindings.allSatisfy { $0.severity == .error })
    }

    // 15. correctness/state-mutation-in-body
    @Test func stateMutationInBodyPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct CounterView: View {
            @State private var count = 0
            var body: some View {
                count += 1
                return Text("\\(count)")
            }
        }
        """
        let good = """
        import SwiftUI
        struct CounterView: View {
            @State private var count = 0
            var body: some View {
                Button("Tap") {
                    count += 1
                }
            }
        }
        """
        #expect(runRule(StateMutationInBodyRule(), on: bad).count == 1)
        #expect(runRule(StateMutationInBodyRule(), on: good).isEmpty)
    }

    // 16. correctness/onappear-unmanaged-task
    @Test func onAppearUnmanagedTaskPositiveAndNegative() {
        let bad = """
        import SwiftUI
        struct DetailView: View {
            var body: some View {
                Text("Detail")
                    .onAppear {
                        Task { await load() }
                    }
            }
        }
        """
        let good = """
        import SwiftUI
        struct DetailView: View {
            @State private var loadTask: Task<Void, Never>?
            var body: some View {
                Text("Detail")
                    .task { await load() }
                    .onAppear {
                        loadTask = Task { await load() }
                    }
            }
        }
        """
        #expect(runRule(OnAppearUnmanagedTaskRule(), on: bad).count == 1)
        #expect(runRule(OnAppearUnmanagedTaskRule(), on: good).isEmpty)
    }

    // 17. correctness/blocking-cooperative-thread
    @Test func blockingCooperativeThreadPositiveAndNegative() {
        let bad = """
        import Foundation
        func loadData() async {
            let semaphore = DispatchSemaphore(value: 0)
            semaphore.wait()
            Thread.sleep(forTimeInterval: 1.0)
            DispatchQueue.main.sync { }
        }
        """
        let good = """
        import Foundation
        func loadData() async throws {
            try await Task.sleep(for: .seconds(1))
        }
        func syncLegacyHelper() {
            Thread.sleep(forTimeInterval: 0.1)
        }
        """
        #expect(runRule(BlockingCooperativeThreadRule(), on: bad).count == 3)
        #expect(runRule(BlockingCooperativeThreadRule(), on: good).isEmpty)
    }

    // 18. correctness/unchecked-sendable-mutable-state
    @Test func uncheckedSendableMutableStatePositiveAndNegative() {
        let bad = """
        final class CacheBox: @unchecked Sendable {
            var storage: [String: Data] = [:]
        }
        """
        let goodLocked = """
        import Foundation
        final class CacheBox: @unchecked Sendable {
            private let lock = NSLock()
            var storage: [String: Data] = [:]
        }
        """
        let goodImmutable = """
        final class ImmutableBox: @unchecked Sendable {
            let id: String = "a"
        }
        """
        #expect(runRule(UncheckedSendableMutableStateRule(), on: bad).count == 1)
        #expect(runRule(UncheckedSendableMutableStateRule(), on: goodLocked).isEmpty)
        #expect(runRule(UncheckedSendableMutableStateRule(), on: goodImmutable).isEmpty)
    }

    // 19. correctness/actor-reentrancy-stale-check
    @Test func actorReentrancyStaleCheckPositiveAndNegative() {
        let bad = """
        actor ImageCache {
            var images: [String: String] = [:]
            func image(for key: String) async throws -> String {
                if let cached = images[key] { return cached }
                let downloaded = try await download(key)
                images[key] = downloaded
                return downloaded
            }
        }
        """
        let good = """
        actor ImageCache {
            var images: [String: String] = [:]
            func image(for key: String) async throws -> String {
                if let cached = images[key] { return cached }
                let downloaded = try await download(key)
                if let existing = images[key] { return existing }
                images[key] = downloaded
                return downloaded
            }
        }
        """
        #expect(runRule(ActorReentrancyStaleCheckRule(), on: bad).count == 1)
        #expect(runRule(ActorReentrancyStaleCheckRule(), on: good).isEmpty)
    }

    // 20. correctness/unmanaged-observer-teardown
    @Test func unmanagedObserverTeardownPositiveAndNegative() {
        let bad = """
        import Foundation
        func start(_ pub: Any) {
            NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            publisher.sink { _ in }
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in }
        }
        """
        let good = """
        import Foundation
        func start() {
            let token = NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            _ = token
            publisher.sink { _ in }.store(in: &cancellables)
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in }
            _ = timer
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in }
        }
        """
        #expect(runRule(UnmanagedObserverTeardownRule(), on: bad).count == 3)
        #expect(runRule(UnmanagedObserverTeardownRule(), on: good).isEmpty)
    }

    @Test func unmanagedObserverTeardownExemptsAppDelegate() {
        let appDelegates = """
        import Foundation
        import UIKit
        final class MainAppDelegate: NSObject, UIApplicationDelegate {
            func applicationDidFinishLaunching(_ application: UIApplication) {
                NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            }
        }
        extension MainAppDelegate {
            func registerExtra() {
                NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            }
        }
        final class DesktopDelegate: NSObject, NSApplicationDelegate {
            func setup() {
                NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            }
        }
        final class CustomAppDelegate {
            func start() {
                NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            }
        }
        """
        #expect(runRule(UnmanagedObserverTeardownRule(), on: appDelegates).isEmpty)

        let nonDelegates = """
        import Foundation
        final class SessionManager {
            func bind() {
                NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            }
        }
        final class ProfileViewModel {
            func start() {
                NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in }
            }
        }
        """
        #expect(runRule(UnmanagedObserverTeardownRule(), on: nonDelegates).count == 2)
    }

    // 21. correctness/strong-self-escaping-cycle
    @Test func strongSelfEscapingCyclePositiveAndNegative() {
        let bad = """
        final class Controller {
            var onFinish: (() -> Void)?
            func bind() {
                publisher.sink { _ in
                    self.refresh()
                }.store(in: &cancellables)
                self.onFinish = {
                    self.refresh()
                }
            }
            func refresh() {}
        }
        """
        let good = """
        final class Controller {
            var onFinish: (() -> Void)?
            func bind() {
                publisher.sink { [weak self] _ in
                    self?.refresh()
                }.store(in: &cancellables)
                self.onFinish = { [weak self] in
                    self?.refresh()
                }
            }
            func refresh() {}
        }
        """
        #expect(runRule(StrongSelfEscapingCycleRule(), on: bad).count == 2)
        #expect(runRule(StrongSelfEscapingCycleRule(), on: good).isEmpty)
    }

    // 22. correctness/task-detached-without-reason
    @Test func taskDetachedWithoutReasonPositiveAndNegative() {
        let bad = """
        @MainActor
        final class Loader {
            func start() {
                Task.detached {
                    await self.fetch()
                }
            }
            func fetch() async {}
        }
        """
        let good = """
        final class Worker {
            func start() -> Task<Void, Never> {
                Task.detached(priority: .utility) {
                    await compute()
                }
            }
        }
        """
        #expect(runRule(TaskDetachedWithoutReasonRule(), on: bad).count == 1)
        #expect(runRule(TaskDetachedWithoutReasonRule(), on: good).isEmpty)
    }

    // 23. correctness/force-unwrap-production
    @Test func forceUnwrapProductionPositiveAndNegative() {
        let bad = """
        func parse(_ input: String?) -> Int {
            let text = input!
            let val = try! decode(text)
            return val as! Int
        }
        """
        let good = """
        func parse(_ input: String?) -> Int? {
            guard let text = input, let val = try? decode(text) else { return nil }
            return val as? Int
        }
        """
        let preview = """
        import SwiftUI
        #Preview {
            let x: String? = "hi"
            Text(x!)
        }
        """
        #expect(runRule(ForceUnwrapProductionRule(), on: bad, context: .production).count == 3)
        #expect(runRule(ForceUnwrapProductionRule(), on: bad, context: .test).isEmpty)
        #expect(runRule(ForceUnwrapProductionRule(), on: good, context: .production).isEmpty)
        #expect(runRule(ForceUnwrapProductionRule(), on: preview, context: .production).isEmpty)
    }
}
