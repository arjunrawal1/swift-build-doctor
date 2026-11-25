import Foundation
import SwiftSyntax

// MARK: - 17. correctness/blocking-cooperative-thread

public struct BlockingCooperativeThreadRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/blocking-cooperative-thread",
        title: "Blocking synchronization call inside Swift concurrency async context",
        category: .correctness,
        defaultSeverity: .error,
        tags: ["concurrency"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["use-async-await"],
        recommendation: "Replace semaphore wait, Thread.sleep, or DispatchQueue.sync inside async contexts with Task.sleep(for:) or withCheckedContinuation.",
        explanation: "Swift concurrency runs tasks on a fixed-width cooperative thread pool. Blocking a thread with DispatchSemaphore.wait(), Thread.sleep, usleep, or DispatchQueue.sync can starve the pool and deadlock."
    )

    public init() {}

    public var requiredSubstrings: [String] {
        ["wait(", "Thread.sleep", "usleep(", "sleep(", ".sync"]
    }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var asyncDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            if node.signature.effectSpecifiers?.asyncSpecifier != nil {
                asyncDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if node.signature.effectSpecifiers?.asyncSpecifier != nil {
                asyncDepth = max(0, asyncDepth - 1)
            }
        }

        override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
            if node.effectSpecifiers?.asyncSpecifier != nil {
                asyncDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: AccessorDeclSyntax) {
            if node.effectSpecifiers?.asyncSpecifier != nil {
                asyncDepth = max(0, asyncDepth - 1)
            }
        }

        private static let asyncClosureCalls: Set<String> = [
            "Task", "Task.detached", "task", "addTask",
            "withTaskGroup", "withThrowingTaskGroup",
            "withDiscardingTaskGroup", "withThrowingDiscardingTaskGroup",
            "withTaskCancellationHandler",
        ]

        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
            // Stop descending into synchronous/non-async closures (e.g., `serialQueue.async { semaphore.wait() }`
            // or completion handlers inside `withCheckedContinuation`) because they execute outside the
            // Swift concurrency cooperative thread pool.
            guard let enclosingCall = enclosingCallOfClosure(node) else {
                return .visitChildren
            }
            let qualified = ASTHelpers.qualifiedCallee(enclosingCall)
            let callee = ASTHelpers.calleeName(enclosingCall)
            if Self.asyncClosureCalls.contains(qualified) || Self.asyncClosureCalls.contains(callee) {
                return .visitChildren
            }
            return .skipChildren
        }

        private func enclosingCallOfClosure(_ closure: ClosureExprSyntax) -> FunctionCallExprSyntax? {
            if let call = closure.parent?.as(FunctionCallExprSyntax.self) {
                return call
            }
            if let extra = closure.parent?.as(MultipleTrailingClosureElementSyntax.self),
               let list = extra.parent?.as(MultipleTrailingClosureElementListSyntax.self),
               let call = list.parent?.as(FunctionCallExprSyntax.self)
            {
                return call
            }
            if let labeled = closure.parent?.as(LabeledExprSyntax.self),
               let list = labeled.parent?.as(LabeledExprListSyntax.self),
               let call = list.parent?.as(FunctionCallExprSyntax.self)
            {
                return call
            }
            return nil
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let qualified = ASTHelpers.qualifiedCallee(node)
            let callee = ASTHelpers.calleeName(node)

            // Entering a Task / .task / withTaskGroup block starts an async context.
            let entersAsync = qualified == "Task" || qualified == "Task.detached"
                || callee == "task" && node.calledExpression.is(MemberAccessExprSyntax.self)
            if entersAsync {
                asyncDepth += 1
                return .visitChildren
            }

            guard asyncDepth > 0, !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }

            if qualified == "Thread.sleep" || qualified == "Foundation.Thread.sleep" {
                report(node, api: "Thread.sleep", fix: "Replace `Thread.sleep` with `try await Task.sleep(for: ...)` so the cooperative thread is yielded.")
            } else if callee == "usleep" || (callee == "sleep" && node.calledExpression.is(DeclReferenceExprSyntax.self)) {
                // Skip awaited async calls (e.g. `try? await sleep(.milliseconds(500))` calling an injected async closure)
                // and Duration-style / labeled non-POSIX calls (`sleep(for:)`, `sleep(.seconds(1))`).
                if isDirectlyAwaited(node) || isDurationStyleSleep(node) {
                    return .visitChildren
                }
                report(node, api: "\(callee)()", fix: "Replace `\(callee)()` with `try await Task.sleep(for: ...)`.")
            } else if callee == "wait", let member = node.calledExpression.as(MemberAccessExprSyntax.self) {
                let base = member.base?.trimmedDescription.lowercased() ?? ""
                if base.contains("semaphore") || base.contains("sema") || base.contains("group") || base.contains("dispatch") {
                    report(node, api: "\(member.base?.trimmedDescription ?? "").wait()", fix: "Bridge callback/semaphore waits with `withCheckedContinuation` or an `actor`.")
                }
            } else if callee == "sync", let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                      !ASTHelpers.closures(of: node).isEmpty
            {
                let base = member.base?.trimmedDescription.lowercased() ?? ""
                if base.contains("dispatchqueue") || base.hasSuffix("queue") {
                    report(node, api: "\(member.base?.trimmedDescription ?? "").sync", fix: "Convert the queue-protected state to an `actor` or use async dispatch instead of `.sync`.")
                }
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let qualified = ASTHelpers.qualifiedCallee(node)
            let callee = ASTHelpers.calleeName(node)
            let entersAsync = qualified == "Task" || qualified == "Task.detached"
                || callee == "task" && node.calledExpression.is(MemberAccessExprSyntax.self)
            if entersAsync {
                asyncDepth = max(0, asyncDepth - 1)
            }
        }

        private func isDirectlyAwaited(_ node: FunctionCallExprSyntax) -> Bool {
            var current = node.parent
            while let parent = current {
                if parent.is(AwaitExprSyntax.self) {
                    return true
                }
                if parent.is(TryExprSyntax.self) || parent.is(TupleExprSyntax.self) || parent.is(LabeledExprSyntax.self) {
                    current = parent.parent
                    continue
                }
                break
            }
            return false
        }

        private func isDurationStyleSleep(_ node: FunctionCallExprSyntax) -> Bool {
            // POSIX `sleep(_: UInt32)` / `usleep(_: useconds_t)` take a single unlabeled integer argument.
            guard node.arguments.count == 1, let arg = node.arguments.first else {
                return true
            }
            if arg.label != nil {
                return true
            }
            let argText = arg.expression.trimmedDescription
            if argText.hasPrefix(".") || argText.contains("Duration.") {
                return true
            }
            return false
        }

        private func report(_ node: FunctionCallExprSyntax, api: String, fix: String) {
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`\(api)` blocks a Swift concurrency cooperative thread, risking thread-pool starvation or deadlocks.",
                fixSummary: fix,
                fixSteps: [fix]
            ))
        }
    }
}

// MARK: - 18. correctness/unchecked-sendable-mutable-state

public struct UncheckedSendableMutableStateRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/unchecked-sendable-mutable-state",
        title: "@unchecked Sendable type has unguarded mutable stored state",
        category: .correctness,
        defaultSeverity: .error,
        tags: ["swift6", "concurrency"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["guard-with-lock-or-actor"],
        recommendation: "Convert the type to an actor, make stored properties immutable (let), or guard mutable state with Mutex/OSAllocatedUnfairLock/NSLock.",
        explanation: "Marking a type with mutable stored `var` properties as `@unchecked Sendable` without a lock, mutex, queue, or atomic wrapper silences Swift 6 concurrency checking while leaving real data races intact."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["@unchecked"] }

    private static let syncTypeMarkers = [
        "OSAllocatedUnfairLock", "Mutex", "NSLock", "NSRecursiveLock",
        "os_unfair_lock", "DispatchQueue", "ManagedAtomic", "Atomic",
        "pthread_mutex_t", "NSCondition", "DispatchSemaphore",
    ]

    private static let syncNameMarkers = [
        "lock", "mutex", "queue", "sync", "atomic",
    ]

    private static let guardedPropertyWrapperAttributes = [
        "MainActor", "Dependency", "Injected", "Inject", "Service", "Environment", "EnvironmentObject",
    ]

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        // First collect type names that get `@unchecked Sendable` via an extension in this file.
        var extendedUncheckedTypes = Set<String>()
        for stmt in file.syntaxTree.statements {
            if let ext = stmt.item.as(ExtensionDeclSyntax.self),
               Self.hasUncheckedSendable(ext.inheritanceClause)
            {
                extendedUncheckedTypes.insert(ext.extendedType.trimmedDescription)
            }
        }

        let visitor = Visitor(file: file, metadata: metadata, extendedUncheckedTypes: extendedUncheckedTypes)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private static func hasUncheckedSendable(_ clause: InheritanceClauseSyntax?) -> Bool {
        guard let clause else { return false }
        return clause.inheritedTypes.contains { inherited in
            let text = inherited.type.trimmedDescription
            return text.contains("@unchecked") && text.contains("Sendable")
        }
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        let extendedUncheckedTypes: Set<String>
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata, extendedUncheckedTypes: Set<String>) {
            self.file = file
            self.metadata = metadata
            self.extendedUncheckedTypes = extendedUncheckedTypes
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
            // Skip @MainActor-isolated classes and preview declarations.
            guard !ASTHelpers.hasAttribute("MainActor", in: node.attributes),
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            let name = node.name.text
            if UncheckedSendableMutableStateRule.hasUncheckedSendable(node.inheritanceClause)
                || extendedUncheckedTypes.contains(name)
            {
                checkMembers(node.memberBlock.members, typeName: name, node: node)
            }
            return .visitChildren
        }

        private func checkMembers(_ members: MemberBlockItemListSyntax, typeName: String, node: some SyntaxProtocol) {
            var mutableStoredVars = [String]()
            var hasSyncPrimitive = false

            for member in members {
                guard let varDecl = member.decl.as(VariableDeclSyntax.self) else { continue }
                let declText = varDecl.trimmedDescription

                // Recognize both instance and `static let` synchronization primitives.
                if UncheckedSendableMutableStateRule.syncTypeMarkers.contains(where: { declText.contains($0) }) {
                    hasSyncPrimitive = true
                    continue
                }

                let isStatic = varDecl.modifiers.contains {
                    $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
                }

                // Check name-based lock hints even on `static let` (e.g. `static let lock = ...`).
                let isLockNamed = varDecl.bindings.contains { binding in
                    let lowerName = binding.pattern.trimmedDescription.lowercased()
                    return UncheckedSendableMutableStateRule.syncNameMarkers.contains(where: { lowerName == $0 || lowerName.hasSuffix($0) })
                }
                if isLockNamed {
                    hasSyncPrimitive = true
                    continue
                }

                if isStatic { continue }

                // Treat @MainActor-isolated properties and DI property wrappers (@Dependency, etc.) as guarded.
                if UncheckedSendableMutableStateRule.guardedPropertyWrapperAttributes.contains(where: {
                    ASTHelpers.hasAttribute($0, in: varDecl.attributes)
                }) {
                    continue
                }

                for binding in varDecl.bindings {
                    let propName = binding.pattern.trimmedDescription
                    if varDecl.bindingSpecifier.tokenKind == .keyword(.var),
                       !ASTHelpers.isComputedProperty(varDecl)
                    {
                        mutableStoredVars.append(propName)
                    }
                }
            }

            if !mutableStoredVars.isEmpty && !hasSyncPrimitive {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`\(typeName)` conforms to `@unchecked Sendable` with mutable stored properties (\(mutableStoredVars.joined(separator: ", "))) and no lock, mutex, or queue guarding access.",
                    fixSummary: "Convert `\(typeName)` to an `actor`, make properties `let`, or guard mutations with `Mutex`/`OSAllocatedUnfairLock`.",
                    fixSteps: [
                        "Prefer converting `\(typeName)` to an `actor` or `@MainActor` isolated type.",
                        "If synchronous access is required, wrap mutable state inside `Mutex` (Swift 6 Synchronization) or `OSAllocatedUnfairLock`.",
                    ]
                ))
            }
        }
    }
}

// MARK: - 19. correctness/actor-reentrancy-stale-check

public struct ActorReentrancyStaleCheckRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/actor-reentrancy-stale-check",
        title: "Actor state checked before await and mutated after suspension",
        category: .correctness,
        defaultSeverity: .warn,
        tags: ["concurrency", "swift6"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["guard-actor-reentrancy"],
        recommendation: "Re-validate actor state after `await` or store in-flight `Task` handles to coalesce concurrent callers.",
        explanation: "Actors are reentrant across `await` suspension points (SE-0306). Checking an actor property before `await` and mutating that property after `await` without re-checking allows interleaved callers to corrupt state or duplicate work."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["actor "] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        guard file.content.contains("await") else { return [] }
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

        override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
            var storedVars = Set<String>()
            for member in node.memberBlock.members {
                if let varDecl = member.decl.as(VariableDeclSyntax.self),
                   varDecl.bindingSpecifier.tokenKind == .keyword(.var),
                   !ASTHelpers.isComputedProperty(varDecl)
                {
                    for binding in varDecl.bindings {
                        if let ident = binding.pattern.as(IdentifierPatternSyntax.self) {
                            storedVars.insert(ident.identifier.text)
                        }
                    }
                }
            }
            guard !storedVars.isEmpty else { return .visitChildren }

            for member in node.memberBlock.members {
                guard let fn = member.decl.as(FunctionDeclSyntax.self),
                      fn.signature.effectSpecifiers?.asyncSpecifier != nil,
                      let body = fn.body
                else { continue }
                analyzeActorFunction(fn, body: body, storedVars: storedVars)
            }
            return .visitChildren
        }

        private func analyzeActorFunction(_ fn: FunctionDeclSyntax, body: CodeBlockSyntax, storedVars: Set<String>) {
            var checkedBeforeAwait = Set<String>()
            var seenAwait = false
            var recheckedAfterAwait = Set<String>()

            for item in body.statements {
                if !seenAwait {
                    if let guardStmt = item.item.as(GuardStmtSyntax.self) {
                        checkedBeforeAwait.formUnion(referencedProperties(in: guardStmt.conditions, known: storedVars))
                        // Only an `await` in the guard condition itself suspends the fall-through path;
                        // an `await` inside the early-exiting `else { ... return/throw }` does not.
                        if containsAwait(guardStmt.conditions) {
                            seenAwait = true
                        }
                    } else if let ifExpr = extractIfExpr(item) {
                        checkedBeforeAwait.formUnion(referencedProperties(in: ifExpr.conditions, known: storedVars))
                        if containsFallthroughAwait(in: ifExpr) {
                            seenAwait = true
                        }
                    } else if containsAwait(item) {
                        seenAwait = true
                    }
                } else {
                    // Check if the statement re-validates a previously checked property.
                    if let guardStmt = item.item.as(GuardStmtSyntax.self) {
                        recheckedAfterAwait.formUnion(referencedProperties(in: guardStmt.conditions, known: storedVars))
                    } else if let ifExpr = extractIfExpr(item) {
                        recheckedAfterAwait.formUnion(referencedProperties(in: ifExpr.conditions, known: storedVars))
                    }

                    // Check if the statement mutates a property checked before await without re-checking.
                    let mutated = mutatedProperties(in: item, known: storedVars)
                    for prop in mutated.sorted() {
                        if checkedBeforeAwait.contains(prop) && !recheckedAfterAwait.contains(prop) {
                            findings.append(file.makeFinding(
                                metadata: metadata,
                                node: item,
                                message: "Actor property `\(prop)` is checked before `await` in `\(fn.name.text)` and mutated after suspension without re-checking (SE-0306 reentrancy).",
                                fixSummary: "Re-check `\(prop)` after `await` or cache the in-flight `Task` before suspending.",
                                fixSteps: [
                                    "Re-validate the precondition on `\(prop)` after the `await` resumes.",
                                    "For deduplicated fetches/caches, store an in-flight `Task` in actor state before `await`.",
                                ]
                            ))
                            return
                        }
                    }
                }
            }
        }

        /// Returns true only if `ifExpr` can suspend with `await` on a path that falls through to subsequent statements.
        /// An early-exiting branch (`if let existing = cache[k] { return try await existing.value }`) does NOT suspend
        /// the fall-through path.
        private func containsFallthroughAwait(in ifExpr: IfExprSyntax) -> Bool {
            if containsAwait(ifExpr.conditions) {
                return true
            }
            if !blockAlwaysExits(ifExpr.body) && containsAwait(ifExpr.body) {
                return true
            }
            if let elseBody = ifExpr.elseBody {
                switch elseBody {
                case let .codeBlock(block):
                    if !blockAlwaysExits(block) && containsAwait(block) {
                        return true
                    }
                case let .ifExpr(nested):
                    if containsFallthroughAwait(in: nested) {
                        return true
                    }
                }
            }
            return false
        }

        private func blockAlwaysExits(_ block: CodeBlockSyntax) -> Bool {
            guard let last = block.statements.last else { return false }
            if last.item.is(ReturnStmtSyntax.self) || last.item.is(ThrowStmtSyntax.self)
                || last.item.is(BreakStmtSyntax.self) || last.item.is(ContinueStmtSyntax.self)
            {
                return true
            }
            let text = last.trimmedDescription
            return text.hasPrefix("fatalError(") || text.hasPrefix("preconditionFailure(")
        }

        private func extractIfExpr(_ item: CodeBlockItemSyntax) -> IfExprSyntax? {
            if let ifExpr = item.item.as(IfExprSyntax.self) { return ifExpr }
            if let exprStmt = item.item.as(ExpressionStmtSyntax.self),
               let ifExpr = exprStmt.expression.as(IfExprSyntax.self)
            {
                return ifExpr
            }
            return nil
        }

        private func containsAwait(_ node: some SyntaxProtocol) -> Bool {
            let finder = AwaitPresenceFinder()
            finder.walk(node)
            return finder.found
        }

        private func referencedProperties(in node: some SyntaxProtocol, known: Set<String>) -> Set<String> {
            let collector = IdentifierCollector(known: known)
            collector.walk(node)
            return collector.found
        }

        private func mutatedProperties(in node: some SyntaxProtocol, known: Set<String>) -> Set<String> {
            let collector = MutationCollector(known: known)
            collector.walk(node)
            return collector.mutated
        }
    }

    private final class AwaitPresenceFinder: SyntaxVisitor {
        var found = false
        init() { super.init(viewMode: .sourceAccurate) }
        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }
    }

    private final class IdentifierCollector: SyntaxVisitor {
        let known: Set<String>
        var found = Set<String>()
        init(known: Set<String>) {
            self.known = known
            super.init(viewMode: .sourceAccurate)
        }
        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            if known.contains(node.baseName.text) {
                found.insert(node.baseName.text)
            }
            return .visitChildren
        }
        override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
            if node.base?.trimmedDescription == "self", known.contains(node.declName.baseName.text) {
                found.insert(node.declName.baseName.text)
            }
            return .visitChildren
        }
    }

    private final class MutationCollector: SyntaxVisitor {
        let known: Set<String>
        var mutated = Set<String>()
        init(known: Set<String>) {
            self.known = known
            super.init(viewMode: .sourceAccurate)
        }
        override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
            let elems = Array(node.elements)
            guard elems.count >= 3 else { return .visitChildren }
            for i in 1..<(elems.count - 1) {
                let isAssign = elems[i].is(AssignmentExprSyntax.self)
                    || (elems[i].as(BinaryOperatorExprSyntax.self).map {
                        ["+=", "-=", "*=", "/="].contains($0.operator.text)
                    } ?? false)
                guard isAssign else { continue }
                if let name = extractTargetName(elems[i - 1]) {
                    mutated.insert(name)
                }
            }
            return .visitChildren
        }
        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               ["append", "insert", "remove", "removeValue", "removeAll", "toggle"].contains(member.declName.baseName.text),
               let base = member.base,
               let name = extractTargetName(base)
            {
                mutated.insert(name)
            }
            return .visitChildren
        }
        private func extractTargetName(_ expr: ExprSyntax) -> String? {
            if let ref = expr.as(DeclReferenceExprSyntax.self), known.contains(ref.baseName.text) {
                return ref.baseName.text
            }
            if let member = expr.as(MemberAccessExprSyntax.self), let base = member.base {
                if base.trimmedDescription == "self", known.contains(member.declName.baseName.text) {
                    return member.declName.baseName.text
                }
                return extractTargetName(base)
            }
            if let sub = expr.as(SubscriptCallExprSyntax.self) {
                return extractTargetName(sub.calledExpression)
            }
            return nil
        }
    }
}

// MARK: - 22. correctness/task-detached-without-reason

public struct TaskDetachedWithoutReasonRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/task-detached-without-reason",
        title: "Task.detached strips actor isolation, priority, and task-locals",
        category: .correctness,
        defaultSeverity: .warn,
        tags: ["concurrency"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["use-structured-task"],
        recommendation: "Prefer structured concurrency (async let, TaskGroup) or `Task { ... }` instead of `Task.detached`.",
        explanation: "`Task.detached` drops inherited actor isolation, priority, and task-local values, and when capturing `self` strongly or left unstored in UI code it easily leaks work or causes priority inversions."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["Task.detached"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var uiContextDepth = 0
        var nonisolatedDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes)
                || ASTHelpers.inherits(from: "View", inheritanceClause: node.inheritanceClause)
            {
                uiContextDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: StructDeclSyntax) {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes)
                || ASTHelpers.inherits(from: "View", inheritanceClause: node.inheritanceClause)
            {
                uiContextDepth = max(0, uiContextDepth - 1)
            }
        }

        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes)
                || ASTHelpers.inherits(from: "UIViewController", inheritanceClause: node.inheritanceClause)
            {
                uiContextDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: ClassDeclSyntax) {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes)
                || ASTHelpers.inherits(from: "UIViewController", inheritanceClause: node.inheritanceClause)
            {
                uiContextDepth = max(0, uiContextDepth - 1)
            }
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) {
                uiContextDepth += 1
            } else if node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) }) {
                nonisolatedDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) {
                uiContextDepth = max(0, uiContextDepth - 1)
            } else if node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) }) {
                nonisolatedDepth = max(0, nonisolatedDepth - 1)
            }
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard ASTHelpers.qualifiedCallee(node) == "Task.detached", !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            let hasExplicitPriority = node.arguments.contains { $0.label?.text == "priority" }
            let isStored = isResultAssignedOrReturned(node)
            let isImmediatelyAwaited = isAwaitedDetachedTask(node)
            let inUIContext = uiContextDepth > 0 && nonisolatedDepth == 0
            let capturesSelfStrongly: Bool = {
                guard let closure = ASTHelpers.closures(of: node).first else { return false }
                let captureText = closure.signature?.capture?.trimmedDescription ?? ""
                if captureText.contains("weak self") || captureText.contains("unowned self") {
                    return false
                }
                return SelfReferenceFinder.containsSelf(in: closure.statements)
            }()

            // Skip intentional off-actor offloads: `await Task.detached(priority: ...) { ... }.value`
            if isImmediatelyAwaited && hasExplicitPriority && !capturesSelfStrongly {
                return .visitChildren
            }

            if capturesSelfStrongly {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`Task.detached` captures `self` strongly and strips inherited isolation and task-locals.",
                    fixSummary: "Use structured concurrency (`TaskGroup`/`async let`), a nonisolated async helper, or capture `[weak self]`.",
                    fixSteps: [
                        "Replace `Task.detached` with `Task { ... }` or move background work into a `nonisolated` async function / actor.",
                        "If detached execution is genuinely required, avoid strongly capturing `self`, pass an explicit `priority:`, and store the handle for cancellation.",
                    ]
                ))
            } else if inUIContext && (!hasExplicitPriority || !isStored) {
                let reason: String
                if !hasExplicitPriority && !isStored {
                    reason = "`Task.detached` in `@MainActor`/UI code omits an explicit `priority:` and cancellation handle, dropping inherited context."
                } else if !hasExplicitPriority {
                    reason = "`Task.detached` in `@MainActor`/UI code omits an explicit `priority:` and drops inherited isolation."
                } else {
                    reason = "`Task.detached` in `@MainActor`/UI code is not stored for cancellation and drops inherited isolation."
                }
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: reason,
                    fixSummary: "Use structured concurrency (`TaskGroup`/`async let`), a nonisolated async helper, or `Task { ... }`.",
                    fixSteps: [
                        "Replace `Task.detached` with `Task { ... }` or move background work into a `nonisolated` async function / actor.",
                        "If detached execution is genuinely required, pass an explicit `priority:` and store the handle for cancellation (or `await` its `.value`).",
                    ]
                ))
            }
            return .visitChildren
        }

        private func isAwaitedDetachedTask(_ node: FunctionCallExprSyntax) -> Bool {
            // Matches `await Task.detached(...) { ... }.value` or `await Task.detached(...) { ... }.result`
            var current: Syntax = Syntax(node)
            while let parent = current.parent {
                if parent.is(AwaitExprSyntax.self) {
                    return true
                }
                if parent.is(MemberAccessExprSyntax.self)
                    || parent.is(TryExprSyntax.self)
                    || parent.is(TupleExprSyntax.self)
                {
                    current = parent
                    continue
                }
                break
            }
            return false
        }

        private func isResultAssignedOrReturned(_ node: FunctionCallExprSyntax) -> Bool {
            var current = node.parent
            while let parent = current {
                if parent.is(InitializerClauseSyntax.self)
                    || parent.is(ReturnStmtSyntax.self)
                    || parent.is(SequenceExprSyntax.self)
                {
                    return true
                }
                if parent.is(CodeBlockItemSyntax.self) {
                    return false
                }
                current = parent.parent
            }
            return false
        }
    }
}

enum SelfReferenceFinder {
    static func containsSelf(in node: some SyntaxProtocol) -> Bool {
        let visitor = Finder()
        visitor.walk(node)
        return visitor.found
    }

    private final class Finder: SyntaxVisitor {
        var found = false
        init() { super.init(viewMode: .sourceAccurate) }
        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            if node.baseName.text == "self" {
                found = true
                return .skipChildren
            }
            return .visitChildren
        }
    }
}
