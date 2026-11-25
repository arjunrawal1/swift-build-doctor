import Foundation
import SwiftSyntax

// MARK: - 6. performance/main-thread-sync-io

public struct MainThreadSyncIORule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/main-thread-sync-io",
        title: "Synchronous Data/String(contentsOf:) called on main actor/UI path",
        category: .performance,
        defaultSeverity: .error,
        tags: ["hangs"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["replace-sync-io"],
        recommendation: "Use URLSession.shared.data(from:) or move file reads off the main actor.",
        explanation: "Calling synchronous Data(contentsOf:) or String(contentsOf:) on @MainActor, inside SwiftUI Views, or inside UIViewController/UIView methods blocks the main thread and causes visible UI hangs or watchdog terminations."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["contentsOf:"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var mainThreadDepth = 0
        var backgroundDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            if isMainThreadType(attributes: node.attributes, inheritance: node.inheritanceClause) {
                mainThreadDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: StructDeclSyntax) {
            if isMainThreadType(attributes: node.attributes, inheritance: node.inheritanceClause) {
                mainThreadDepth = max(0, mainThreadDepth - 1)
            }
        }

        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
            if isMainThreadType(attributes: node.attributes, inheritance: node.inheritanceClause) {
                mainThreadDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: ClassDeclSyntax) {
            if isMainThreadType(attributes: node.attributes, inheritance: node.inheritanceClause) {
                mainThreadDepth = max(0, mainThreadDepth - 1)
            }
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) {
                mainThreadDepth += 1
            } else if node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) }) {
                backgroundDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) {
                mainThreadDepth = max(0, mainThreadDepth - 1)
            } else if node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) }) {
                backgroundDepth = max(0, backgroundDepth - 1)
            }
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let qualified = ASTHelpers.qualifiedCallee(node)
            if qualified.contains("DispatchQueue.global") || qualified == "Task.detached" {
                backgroundDepth += 1
                return .visitChildren
            }
            if qualified.contains("DispatchQueue.main") || qualified.contains("MainActor.run") {
                mainThreadDepth += 1
                return .visitChildren
            }

            let callee = ASTHelpers.calleeName(node)
            guard (callee == "Data" || callee == "String"),
                  let contentsArg = node.arguments.first(where: { $0.label?.text == "contentsOf" }),
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }

            let argText = contentsArg.expression.trimmedDescription
            let isNetworkURL = argText.contains("http://") || argText.contains("https://")
            let isBundleLocal = argText.contains("Bundle.main") || argText.contains("Bundle.module")
            if isBundleLocal && !isNetworkURL {
                return .visitChildren
            }

            if (mainThreadDepth > 0 && backgroundDepth == 0) || isNetworkURL {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "Synchronous \(callee)(contentsOf:) blocks the calling thread and risks UI hangs.",
                    fixSummary: "Use `URLSession.shared.data(from:)` for network requests or move file I/O off `@MainActor`.",
                    fixSteps: [
                        "Replace `\(callee)(contentsOf:)` with `let (data, _) = try await URLSession.shared.data(from: url)` for network URLs.",
                        "For large local files, move disk reads onto a background actor or nonisolated async helper.",
                    ]
                ))
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let qualified = ASTHelpers.qualifiedCallee(node)
            if qualified.contains("DispatchQueue.global") || qualified == "Task.detached" {
                backgroundDepth = max(0, backgroundDepth - 1)
            } else if qualified.contains("DispatchQueue.main") || qualified.contains("MainActor.run") {
                mainThreadDepth = max(0, mainThreadDepth - 1)
            }
        }

        private func isMainThreadType(attributes: AttributeListSyntax, inheritance: InheritanceClauseSyntax?) -> Bool {
            if ASTHelpers.hasAttribute("MainActor", in: attributes) { return true }
            let uiBases = ["View", "UIViewController", "UITableViewController", "UICollectionViewController", "UIView", "NSViewController", "NSView"]
            return uiBases.contains { ASTHelpers.inherits(from: $0, inheritanceClause: inheritance) }
        }
    }
}

// MARK: - 7. performance/legacy-image-context

public struct LegacyImageContextRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/legacy-image-context",
        title: "Legacy UIGraphicsBeginImageContext wastes image memory",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["memory"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["use-image-renderer"],
        recommendation: "Migrate from UIGraphicsBeginImageContext to UIGraphicsImageRenderer.",
        explanation: "UIGraphicsBeginImageContext and UIGraphicsBeginImageContextWithOptions always allocate a 4 bytes/pixel sRGB backing store regardless of content, wasting up to 4x memory compared to UIGraphicsImageRenderer."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["UIGraphicsBeginImageContext"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = ASTHelpers.calleeName(node)
            if name == "UIGraphicsBeginImageContext" || name == "UIGraphicsBeginImageContextWithOptions" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "\(name) always allocates 4 bytes/pixel sRGB buffers and lacks wide-color/automatic format selection.",
                    fixSummary: "Replace \(name) with `UIGraphicsImageRenderer(size:)`.",
                    fixSteps: [
                        "Create `let renderer = UIGraphicsImageRenderer(size: size)`.",
                        "Draw inside `renderer.image { context in ... }` instead of managing push/pop/end context calls manually.",
                    ]
                ))
            }
            return .visitChildren
        }
    }
}

// MARK: - 11. performance/inefficient-collection-chain

public struct InefficientCollectionChainRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/inefficient-collection-chain",
        title: "Inefficient chained collection operation allocates intermediate arrays",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["runtime"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["simplify-collection-chain"],
        recommendation: "Use direct stdlib methods (min/max, first(where:), count(where:), contains(where:), flatMap) to avoid unnecessary allocations and O(n log n) sorts.",
        explanation: "Patterns like `.sorted().first`, `.filter(...).first`, `.filter(...).count`, `.filter(...).isEmpty`, `.first(where:) != nil`, and `.map(...).reduce([], +)` allocate temporary arrays or sort entire collections unnecessarily."
    )

    public init() {}

    public var requiredSubstrings: [String] {
        [".sorted", ".filter", ".first(where:", ".reduce("]
    }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
            let memberName = node.declName.baseName.text
            guard let baseCall = node.base?.as(FunctionCallExprSyntax.self),
                  let baseMember = baseCall.calledExpression.as(MemberAccessExprSyntax.self)
            else {
                return .visitChildren
            }
            let baseMethod = baseMember.declName.baseName.text

            // Ignore `.lazy.filter(...)` chains where no intermediate array is allocated.
            if baseMember.base?.trimmedDescription.hasSuffix(".lazy") == true {
                return .visitChildren
            }

            if baseMethod == "sorted" && (memberName == "first" || memberName == "last") {
                let replacement = memberName == "first" ? "min(by:)" : "max(by:)"
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`.sorted().\(memberName)` sorts the entire collection in O(n log n) just to retrieve one element.",
                    fixSummary: "Use `.\(replacement)` for O(n) single-pass lookup.",
                    fixSteps: ["Replace `.sorted(...).\(memberName)` with `.\(replacement)`."]
                ))
            } else if baseMethod == "filter" && memberName == "first" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`.filter(...).first` allocates a filtered array and scans the whole collection.",
                    fixSummary: "Use `.first(where:)` to short-circuit on the first match.",
                    fixSteps: ["Replace `.filter { ... }.first` with `.first { ... }`."]
                ))
            } else if baseMethod == "filter" && memberName == "count" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`.filter(...).count` allocates a temporary array only to measure its length.",
                    fixSummary: "Use `.count(where:)` (or reduce) to count matching elements without allocating.",
                    fixSteps: ["Replace `.filter { ... }.count` with `.count { ... }`."]
                ))
            } else if baseMethod == "filter" && memberName == "isEmpty" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`.filter(...).isEmpty` allocates a temporary array and evaluates every element.",
                    fixSummary: "Use `!contains(where:)` to short-circuit without allocating.",
                    fixSteps: ["Replace `.filter { ... }.isEmpty` with `!contains { ... }`."]
                ))
            }
            return .visitChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            // Detect `.map(...).reduce([], +)`
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "reduce",
                  let baseCall = member.base?.as(FunctionCallExprSyntax.self),
                  let baseMember = baseCall.calledExpression.as(MemberAccessExprSyntax.self),
                  baseMember.declName.baseName.text == "map",
                  node.arguments.count == 2
            else {
                return .visitChildren
            }
            let args = Array(node.arguments)
            let firstArg = args[0].expression.trimmedDescription
            let secondArg = args[1].expression.trimmedDescription
            if firstArg == "[]" && secondArg == "+" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`.map(...).reduce([], +)` concatenates arrays quadratically, causing O(n^2) copying.",
                    fixSummary: "Replace `.map(...).reduce([], +)` with `.flatMap(...)`.",
                    fixSteps: ["Replace `.map { ... }.reduce([], +)` with `.flatMap { ... }`."]
                ))
            }
            return .visitChildren
        }

        override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
            let elements = Array(node.elements)
            guard elements.count >= 3 else { return .visitChildren }
            for i in 1..<(elements.count - 1) {
                guard let binOp = elements[i].as(BinaryOperatorExprSyntax.self) else { continue }
                let op = binOp.operator.text
                guard op == "!=" || op == "==" else { continue }
                let lhs = elements[i - 1]
                let rhs = elements[i + 1]
                let targetExpr: ExprSyntax?
                if rhs.trimmedDescription == "nil" {
                    targetExpr = lhs
                } else if lhs.trimmedDescription == "nil" {
                    targetExpr = rhs
                } else {
                    targetExpr = nil
                }
                guard let call = targetExpr?.as(FunctionCallExprSyntax.self),
                      let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                      member.declName.baseName.text == "first",
                      call.arguments.contains(where: { $0.label?.text == "where" })
                else {
                    continue
                }
                let suggestion = op == "!=" ? "contains(where:)" : "!contains(where:)"
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "Comparing `.first(where:)` against `nil` is less clear than `contains(where:)`.",
                    fixSummary: "Replace `.first(where:) \(op) nil` with `.\(suggestion)`.",
                    fixSteps: ["Replace `.first(where:) \(op) nil` with `.\(suggestion)`."]
                ))
            }
            return .visitChildren
        }
    }
}

// MARK: - 12. performance/await-in-loop

public struct AwaitInLoopRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/await-in-loop",
        title: "Sequential await inside for loop",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["runtime", "concurrency"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["use-task-group"],
        recommendation: "Fan out independent async calls concurrently with withTaskGroup or withThrowingTaskGroup.",
        explanation: "Awaiting independent async operations sequentially inside a `for` loop creates an async waterfall whose latency scales linearly with collection length."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["await"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        guard file.content.contains("for ") else { return [] }
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
            // `for await x in stream` is an AsyncSequence consumer, not a waterfall.
            guard node.awaitKeyword == nil, !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            // Skip loops that intentionally do rate limiting / retry sleeps or sequential short-circuit searches (`return`/`break`).
            let bodyText = node.body.trimmedDescription
            if bodyText.contains("Task.sleep") || DirectExitFinder.hasDirectEarlyExit(in: node.body) {
                return .visitChildren
            }
            // Find direct await expressions in the loop body (not inside nested closures or nested loops).
            let finder = DirectAwaitFinder()
            finder.walk(node.body)
            let loopVars = Self.boundIdentifiers(in: node.pattern)
            // Skip loops collecting already-spawned concurrent tasks (e.g. `for task in tasks { await task.value }`).
            let nonTaskCollectAwaits = finder.awaits.filter { !Self.isAwaitingSpawnedTaskValue($0, loopVars: loopVars) }
            if let firstAwait = nonTaskCollectAwaits.first {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: firstAwait,
                    message: "Awaiting inside a `for` loop executes each iteration serially instead of concurrently.",
                    fixSummary: "Use `withTaskGroup` / `withThrowingTaskGroup` if iterations are independent.",
                    fixSteps: [
                        "If each iteration is independent, launch child tasks inside `withThrowingTaskGroup` and collect their results.",
                        "If sequential execution is intentional (e.g. ordering or rate limiting), add `// swift-doctor-disable-next-line performance/await-in-loop`.",
                    ]
                ))
            }
            return .visitChildren
        }

        private static func boundIdentifiers(in pattern: PatternSyntax) -> Set<String> {
            final class PatternIdentCollector: SyntaxVisitor {
                var names = Set<String>()
                init() { super.init(viewMode: .sourceAccurate) }
                override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
                    names.insert(node.identifier.text)
                    return .visitChildren
                }
            }
            let c = PatternIdentCollector()
            c.walk(pattern)
            return c.names
        }

        private static func isAwaitingSpawnedTaskValue(_ awaitExpr: AwaitExprSyntax, loopVars: Set<String>) -> Bool {
            guard let member = awaitExpr.expression.as(MemberAccessExprSyntax.self) else {
                return false
            }
            let prop = member.declName.baseName.text
            guard prop == "value" || prop == "result",
                  let base = member.base?.trimmedDescription
            else {
                return false
            }
            return loopVars.contains(base) || base.lowercased().contains("task")
        }
    }

    private final class DirectExitFinder: SyntaxVisitor {
        var found = false

        static func hasDirectEarlyExit(in body: CodeBlockSyntax) -> Bool {
            let finder = DirectExitFinder()
            finder.walk(body)
            return finder.found
        }

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_ node: BreakStmtSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }
    }

    private final class DirectAwaitFinder: SyntaxVisitor {
        var awaits = [AwaitExprSyntax]()

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
            awaits.append(node)
            return .skipChildren
        }
    }
}
