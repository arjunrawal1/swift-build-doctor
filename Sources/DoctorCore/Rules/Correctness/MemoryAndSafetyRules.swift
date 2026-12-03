import Foundation
import SwiftSyntax

// MARK: - 20. correctness/unmanaged-observer-teardown

public struct UnmanagedObserverTeardownRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/unmanaged-observer-teardown",
        title: "Discarded observer, Combine cancellable, or scheduled timer",
        category: .correctness,
        defaultSeverity: .error,
        tags: ["memory"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["store-cancellation-token"],
        recommendation: "Store and cancel/remove observer tokens, Combine cancellables (.store(in:)), and repeating Timers on teardown.",
        explanation: "Discarding the token returned by NotificationCenter.addObserver(forName:...), a Combine `.sink` AnyCancellable, or a repeating Timer.scheduledTimer leaks observers or cancels subscriptions prematurely. Process-lifetime `UIApplicationDelegate` and `NSApplicationDelegate` notification observers are exempt."
    )

    public init() {}

    public var requiredSubstrings: [String] {
        ["addObserver(", ".sink", "scheduledTimer("]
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

        override func visit(_ node: CodeBlockItemSyntax) -> SyntaxVisitorContinueKind {
            // Only flag expressions whose result is completely discarded (statement-level ExprSyntax, not assigned/returned).
            guard let expr = node.item.as(ExprSyntax.self),
                  let call = expr.as(FunctionCallExprSyntax.self),
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }

            let callee = ASTHelpers.calleeName(call)
            let qualified = ASTHelpers.qualifiedCallee(call)

            if callee == "addObserver",
               call.arguments.contains(where: { $0.label?.text == "forName" })
            {
                // Skip process-lifetime application delegates (`UIApplicationDelegate`, `NSApplicationDelegate`, or `*AppDelegate`).
                if isInsideAppDelegate(node) {
                    return .visitChildren
                }
                // Skip tokens implicitly returned from a value-producing closure (e.g. `items.map { NotificationCenter.default.addObserver(...) }`).
                if isImplicitlyReturnedFromClosure(node) {
                    return .visitChildren
                }
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: call,
                    message: "Return token of `NotificationCenter.addObserver(forName:...)` is discarded and can never be removed.",
                    fixSummary: "Store the returned token and remove it in `deinit`, or iterate `NotificationCenter.default.notifications(named:)` in `.task`.",
                    fixSteps: [
                        "Store the token returned by `addObserver(forName:...)` and call `removeObserver(token)` during teardown.",
                        "Or migrate to `for await note in NotificationCenter.default.notifications(named: ...)` inside a `.task`.",
                    ]
                ))
            } else if callee == "sink", call.calledExpression.is(MemberAccessExprSyntax.self) {
                if isImplicitlyReturnedFromClosure(node) {
                    return .visitChildren
                }
                // If `.store(in:)` were chained, the outermost statement call would be `store`, not `sink`.
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: call,
                    message: "Combine `.sink` returns an `AnyCancellable` that is immediately discarded, cancelling the subscription.",
                    fixSummary: "Chain `.store(in: &cancellables)` or assign the `AnyCancellable` to a stored property.",
                    fixSteps: ["Append `.store(in: &cancellables)` to the `.sink` call."]
                ))
            } else if callee == "scheduledTimer", qualified.contains("Timer") {
                if isImplicitlyReturnedFromClosure(node) {
                    return .visitChildren
                }
                let isNonRepeating = call.arguments.contains {
                    $0.label?.text == "repeats" && $0.expression.trimmedDescription == "false"
                }
                // Recognize self-invalidating timers whose callback calls `timer.invalidate()` or `$0.invalidate()`.
                let selfInvalidates = ASTHelpers.closures(of: call).contains { closure in
                    closure.statements.trimmedDescription.contains(".invalidate()")
                }
                if !isNonRepeating && !selfInvalidates {
                    findings.append(file.makeFinding(
                        metadata: metadata,
                        node: call,
                        message: "Repeating `Timer.scheduledTimer` is not stored, so it cannot be invalidated on teardown.",
                        fixSummary: "Store the `Timer` reference and call `timer?.invalidate()` in `deinit` or teardown.",
                        fixSteps: ["Assign the returned `Timer` to a property and call `invalidate()` when no longer needed."]
                    ))
                }
            }
            return .visitChildren
        }

        /// Returns true if `node` sits inside a process-lifetime application delegate
        /// (`UIApplicationDelegate`, `NSApplicationDelegate`, or a type/extension named `*AppDelegate`).
        private func isInsideAppDelegate(_ node: some SyntaxProtocol) -> Bool {
            var current = node.parent
            while let parent = current {
                if let cls = parent.as(ClassDeclSyntax.self) {
                    if cls.name.text.hasSuffix("AppDelegate")
                        || ASTHelpers.inherits(from: "UIApplicationDelegate", inheritanceClause: cls.inheritanceClause)
                        || ASTHelpers.inherits(from: "NSApplicationDelegate", inheritanceClause: cls.inheritanceClause)
                    {
                        return true
                    }
                    return false
                }
                if let ext = parent.as(ExtensionDeclSyntax.self) {
                    let typeName = ext.extendedType.trimmedDescription
                    if typeName.hasSuffix("AppDelegate")
                        || ASTHelpers.inherits(from: "UIApplicationDelegate", inheritanceClause: ext.inheritanceClause)
                        || ASTHelpers.inherits(from: "NSApplicationDelegate", inheritanceClause: ext.inheritanceClause)
                    {
                        return true
                    }
                    return false
                }
                if parent.is(StructDeclSyntax.self) || parent.is(ActorDeclSyntax.self) || parent.is(EnumDeclSyntax.self) {
                    return false
                }
                current = parent.parent
            }
            return false
        }

        /// Returns true if `item` is the final expression of a closure whose enclosing call's
        /// result is consumed (e.g., `observers = names.map { NotificationCenter.default.addObserver(...) }`).
        private func isImplicitlyReturnedFromClosure(_ item: CodeBlockItemSyntax) -> Bool {
            guard let itemList = item.parent?.as(CodeBlockItemListSyntax.self),
                  itemList.last?.id == item.id,
                  let closure = itemList.parent?.as(ClosureExprSyntax.self)
            else {
                return false
            }
            // Locate the call receiving this closure (either trailing closure or argument).
            var current: Syntax? = closure.parent
            while let parent = current {
                if let call = parent.as(FunctionCallExprSyntax.self) {
                    let name = ASTHelpers.calleeName(call)
                    if name == "map" || name == "compactMap" || name == "flatMap" {
                        return true
                    }
                    // Also allow returning from a closure directly assigned/returned (e.g. `let factory = { ... }`).
                    return false
                }
                if parent.is(InitializerClauseSyntax.self)
                    || parent.is(ReturnStmtSyntax.self)
                    || parent.is(SequenceExprSyntax.self)
                {
                    return true
                }
                if parent.is(LabeledExprSyntax.self) || parent.is(LabeledExprListSyntax.self)
                    || parent.is(MultipleTrailingClosureElementSyntax.self)
                {
                    current = parent.parent
                    continue
                }
                break
            }
            return false
        }
    }
}

// MARK: - 21. correctness/strong-self-escaping-cycle

public struct StrongSelfEscapingCycleRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/strong-self-escaping-cycle",
        title: "Strong self capture inside stored escaping closure in class",
        category: .correctness,
        defaultSeverity: .warn,
        tags: ["memory"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["capture-weak-self"],
        recommendation: "Add `[weak self]` to long-lived escaping closures inside reference types to prevent ARC retain cycles.",
        explanation: "Capturing `self` strongly inside a Combine `.sink`, `Timer.scheduledTimer`, `NotificationCenter.addObserver(forName:)`, or stored callback property on a class creates a retain cycle that leaks the object."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["class "] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        guard file.content.contains("self") else { return [] }
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var classDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
            classDepth += 1
            return .visitChildren
        }

        override func visitPost(_ node: ClassDeclSyntax) {
            classDepth = max(0, classDepth - 1)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            // Structs inside classes cannot create class retain cycles for their own `self`.
            .skipChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard classDepth > 0, !ASTHelpers.isInsidePreview(node) else { return .visitChildren }
            let callee = ASTHelpers.calleeName(node)
            let isLongLived = (callee == "sink" && node.calledExpression.is(MemberAccessExprSyntax.self))
                || (callee == "scheduledTimer" && ASTHelpers.qualifiedCallee(node).contains("Timer"))
                || (callee == "addObserver" && node.arguments.contains { $0.label?.text == "forName" })

            guard isLongLived else { return .visitChildren }
            for closure in ASTHelpers.closures(of: node) {
                checkClosure(closure, contextDescription: callee)
            }
            return .visitChildren
        }

        override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
            guard classDepth > 0, !ASTHelpers.isInsidePreview(node) else { return .visitChildren }
            let elems = Array(node.elements)
            guard elems.count >= 3 else { return .visitChildren }
            for i in 1..<(elems.count - 1) where elems[i].is(AssignmentExprSyntax.self) {
                let lhs = elems[i - 1].trimmedDescription
                // Assigning a closure to a property on `self` (e.g. `self.onComplete = { ... }`).
                if lhs.hasPrefix("self."), let closure = elems[i + 1].as(ClosureExprSyntax.self) {
                    checkClosure(closure, contextDescription: lhs)
                }
            }
            return .visitChildren
        }

        private func checkClosure(_ closure: ClosureExprSyntax, contextDescription: String) {
            let captureText = closure.signature?.capture?.trimmedDescription ?? ""
            if captureText.contains("weak self") || captureText.contains("unowned self") {
                return
            }
            if SelfReferenceFinder.containsSelf(in: closure.statements) {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: closure,
                    message: "Stored escaping closure (`\(contextDescription)`) captures `self` strongly inside a class, risking an ARC retain cycle.",
                    fixSummary: "Capture `[weak self]` in the closure capture list.",
                    fixSteps: [
                        "Add `[weak self]` to the closure signature and safely unwrap `guard let self else { return }`.",
                    ]
                ))
            }
        }
    }
}

// MARK: - 23. correctness/force-unwrap-production

public struct ForceUnwrapProductionRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/force-unwrap-production",
        title: "Force unwrap (!), try!, or as! in production code",
        category: .correctness,
        defaultSeverity: .warn,
        tags: ["safety"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["safe-unwrap"],
        recommendation: "Replace force unwraps (`!`), `try!`, and `as!` with `guard let`, `if let`, or typed error propagation.",
        explanation: "Force unwrapping optionals, throwing calls, or casts in production Swift code triggers immediate runtime crashes when assumptions fail on real user data."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["!"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        // Only flag production files (exclude test, preview, and generated contexts).
        guard file.fileContext == .production else { return [] }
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

        override func visit(_ node: ForceUnwrapExprSyntax) -> SyntaxVisitorContinueKind {
            guard !ASTHelpers.isInsidePreview(node) else { return .visitChildren }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "Force unwrap `\(node.trimmedDescription)` in production code crashes if the value is nil.",
                fixSummary: "Use `guard let`, `if let`, or nil-coalescing (`??`) instead of `!`.",
                fixSteps: ["Safely unwrap the optional with `guard let` or handle the nil case explicitly."]
            ))
            return .visitChildren
        }

        override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.questionOrExclamationMark?.tokenKind == .exclamationMark,
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`try!` in production code crashes if the throwing expression fails.",
                fixSummary: "Propagate errors with `try` or handle failure with `do`/`catch` or `try?`.",
                fixSteps: ["Replace `try!` with `do { ... } catch { ... }` or propagate the error."]
            ))
            return .visitChildren
        }

        override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.questionOrExclamationMark?.tokenKind == .exclamationMark,
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            reportForceCast(node)
            return .visitChildren
        }

        override func visit(_ node: UnresolvedAsExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.questionOrExclamationMark?.tokenKind == .exclamationMark,
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            reportForceCast(node)
            return .visitChildren
        }

        private func reportForceCast(_ node: some SyntaxProtocol) {
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "Forced cast `as!` in production code crashes if the runtime type differs.",
                fixSummary: "Use conditional cast `as?` with `guard let` / `if let`.",
                fixSteps: ["Replace `as!` with `guard let value = expr as? TargetType else { ... }`."]
            ))
        }
    }
}
