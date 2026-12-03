import Foundation
import SwiftSyntax

// MARK: - 13. correctness/observed-object-inline-init

public struct ObservedObjectInlineInitRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/observed-object-inline-init",
        title: "@ObservedObject initialized inline inside View",
        category: .correctness,
        defaultSeverity: .error,
        tags: ["swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["use-state-object"],
        recommendation: "Change @ObservedObject to @StateObject (or @State with @Observable) when the View owns the object's lifecycle.",
        explanation: "Initializing an @ObservedObject inline inside a SwiftUI View recreates the object every time the parent re-renders the View, losing state and leaking active subscriptions."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["@ObservedObject"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var viewDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            if ASTHelpers.inherits(from: "View", inheritanceClause: node.inheritanceClause) {
                viewDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: StructDeclSyntax) {
            if ASTHelpers.inherits(from: "View", inheritanceClause: node.inheritanceClause) {
                viewDepth = max(0, viewDepth - 1)
            }
        }

        override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
            guard viewDepth > 0,
                  ASTHelpers.hasAttribute("ObservedObject", in: node.attributes),
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            for binding in node.bindings {
                guard let initializer = binding.initializer,
                      Self.isInlineFactoryOrConstructorCall(initializer.value)
                else { continue }
                let name = binding.pattern.trimmedDescription
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`@ObservedObject var \(name)` is initialized inline inside a View and will be recreated on every parent re-render.",
                    fixSummary: "Change `@ObservedObject` to `@StateObject` (or `@State` with `@Observable`).",
                    fixSteps: [
                        "Replace `@ObservedObject` with `@StateObject` so SwiftUI owns and persists the instance across view redraws.",
                        "Or, if the object is injected from a parent, remove the inline default initializer.",
                    ]
                ))
            }
            return .visitChildren
        }

        /// Returns true only for constructor/factory call expressions (e.g. `ViewModel()`, `ViewModel.make()`),
        /// excluding singleton/shared property accesses like `AppEnvironment.current` or `Store.shared`.
        private static func isInlineFactoryOrConstructorCall(_ expr: ExprSyntax) -> Bool {
            var current = expr
            while true {
                if let tryExpr = current.as(TryExprSyntax.self) {
                    current = tryExpr.expression
                } else if let force = current.as(ForceUnwrapExprSyntax.self) {
                    current = force.expression
                } else if let tuple = current.as(TupleExprSyntax.self),
                          tuple.elements.count == 1,
                          let only = tuple.elements.first
                {
                    current = only.expression
                } else {
                    break
                }
            }
            return current.is(FunctionCallExprSyntax.self)
        }
    }
}

// MARK: - 14. correctness/foreach-unstable-id

public struct ForEachUnstableIDRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/foreach-unstable-id",
        title: "ForEach uses unstable identity (offset, indices, or UUID())",
        category: .correctness,
        defaultSeverity: .error,
        tags: ["swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["use-stable-id"],
        recommendation: "Conform elements to Identifiable with a stable identifier instead of keying ForEach by offset, index, or UUID().",
        explanation: "Keying ForEach by `.offset`, `.indices`, or a freshly generated `UUID()` corrupts row state, breaks animations, and can crash on insertions or deletions. Dynamic, stateful, animated, or mutating loops are reported as `error`; simple static read-only presentational `.offset`/`.indices` loops are reported as `warn`."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["ForEach"] }

    private static let statefulControls: Set<String> = [
        "TextField", "SecureField", "TextEditor", "Toggle", "Picker",
        "Slider", "Stepper", "DatePicker", "ColorPicker", "PhotosPicker",
    ]

    private static let dynamicModifiers: Set<String> = [
        "onDelete", "onMove", "swipeActions", "animation", "transition", "matchedGeometryEffect",
    ]

    private static let mutatingMethods: Set<String> = [
        "append", "remove", "removeAll", "removeLast", "removeFirst",
        "removeAtOffsets", "move", "insert", "toggle", "sort", "reverse",
    ]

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
            guard ASTHelpers.calleeName(node) == "ForEach", !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            let args = Array(node.arguments)
            let idArg = args.first(where: { $0.label?.text == "id" })
            let idText = idArg?.expression.trimmedDescription ?? ""
            let firstArgText = args.first?.expression.trimmedDescription ?? ""

            if idText == #"\.offset"# || idText == #"\.0"# {
                let isDynamic = isDynamicOrStatefulContext(for: node)
                let severity: Severity = isDynamic ? .error : .warn
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: idArg.map(Syntax.init) ?? Syntax(node),
                    severity: severity,
                    message: "ForEach uses `id: \(idText)` (positional offset), which shifts whenever items are inserted, removed, or reordered.",
                    fixSummary: "Key ForEach by a stable model identifier (`Identifiable` or `id: \\.id`).",
                    fixSteps: [
                        "Conform the element type to `Identifiable` with a stable `id` property.",
                        "Pass the collection directly to `ForEach(items)` instead of `enumerated()` with `id: \\.offset`.",
                    ]
                ))
            } else if idText.contains("UUID()") {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: idArg.map(Syntax.init) ?? Syntax(node),
                    severity: .error,
                    message: "ForEach generates a new `UUID()` as an identity key during view evaluation, destroying view state every render.",
                    fixSummary: "Store a stable `id` on each model item instead of calling `UUID()` inside ForEach.",
                    fixSteps: ["Assign a persistent `let id: UUID` on the model struct and conform to `Identifiable`."]
                ))
            } else if firstArgText.hasSuffix(".indices") && idText == #"\.self"# {
                let isDynamic = isDynamicOrStatefulContext(for: node)
                let severity: Severity = isDynamic ? .error : .warn
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    severity: severity,
                    message: "ForEach iterates `\(firstArgText)` with `id: \\.self`, binding view identity to array indices.",
                    fixSummary: "Iterate over `Identifiable` elements directly instead of `.indices`.",
                    fixSteps: ["Conform the element type to `Identifiable` and iterate `ForEach(items)` (or `ForEach($items)` for bindings)."]
                ))
            } else if let firstClosure = ASTHelpers.closures(of: node).first {
                // Check for `.id(UUID())` directly inside ForEach body.
                if let uuidIDCall = findDynamicUUIDModifier(in: firstClosure.statements) {
                    findings.append(file.makeFinding(
                        metadata: metadata,
                        node: uuidIDCall,
                        severity: .error,
                        message: "`.id(UUID())` inside ForEach creates a brand-new view identity on every redraw.",
                        fixSummary: "Use a stable model identifier in `.id(...)` or remove `.id(UUID())`.",
                        fixSteps: ["Replace `.id(UUID())` with a stable property from the model item."]
                    ))
                }
            }
            return .visitChildren
        }

        private func isDynamicOrStatefulContext(for node: FunctionCallExprSyntax) -> Bool {
            // Check modifiers chained directly on the ForEach (e.g. `.onDelete`, `.onMove`, `.animation`, `.transition`).
            if ASTHelpers.hasChainedModifier(named: ForEachUnstableIDRule.dynamicModifiers, on: node) {
                return true
            }
            // Check arguments and closure bodies for `$binding` references, interactive controls, animations, or mutations.
            let text = node.trimmedDescription
            if text.range(of: #"\$[A-Za-z_][A-Za-z0-9_]*"#, options: .regularExpression) != nil {
                return true
            }
            let inspector = DynamicLoopInspector()
            inspector.walk(node)
            return inspector.isDynamic
        }

        private func findDynamicUUIDModifier(in statements: CodeBlockItemListSyntax) -> FunctionCallExprSyntax? {
            let finder = UUIDModifierFinder()
            finder.walk(statements)
            return finder.match
        }
    }

    private final class DynamicLoopInspector: SyntaxVisitor {
        var isDynamic = false
        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = ASTHelpers.calleeName(node)
            if ForEachUnstableIDRule.statefulControls.contains(name)
                || name == "withAnimation"
                || ForEachUnstableIDRule.dynamicModifiers.contains(name)
                || ForEachUnstableIDRule.mutatingMethods.contains(name)
            {
                isDynamic = true
                return .skipChildren
            }
            return .visitChildren
        }

        override func visit(_ node: AssignmentExprSyntax) -> SyntaxVisitorContinueKind {
            isDynamic = true
            return .skipChildren
        }

        override func visit(_ node: BinaryOperatorExprSyntax) -> SyntaxVisitorContinueKind {
            if ["+=", "-=", "*=", "/=", "%=", "&=", "|=", "^="].contains(node.operator.text) {
                isDynamic = true
                return .skipChildren
            }
            return .visitChildren
        }
    }

    private final class UUIDModifierFinder: SyntaxVisitor {
        var match: FunctionCallExprSyntax?
        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.text == "id",
               node.arguments.contains(where: { $0.expression.trimmedDescription.contains("UUID()") })
            {
                match = node
                return .skipChildren
            }
            return .visitChildren
        }
    }
}

// MARK: - 15. correctness/state-mutation-in-body

public struct StateMutationInBodyRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/state-mutation-in-body",
        title: "SwiftUI state mutated synchronously inside View.body",
        category: .correctness,
        defaultSeverity: .error,
        tags: ["swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["move-state-mutation"],
        recommendation: "Derive values cleanly in body or move state mutations into actions, .onChange, or .task.",
        explanation: "Modifying @State, @Binding, or @StateObject synchronously while SwiftUI evaluates View.body causes undefined behavior, runtime warnings, and infinite re-render loops."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["@State", "@Binding", "@StateObject"] }

    private static let stateWrappers: Set<String> = ["State", "Binding", "StateObject"]
    private static let syncBuilderContainers: Set<String> = [
        "VStack", "HStack", "ZStack", "Group", "List", "ScrollView", "Form", "Section",
        "NavigationStack", "NavigationView", "LazyVStack", "LazyHStack", "Grid", "GridRow", "ForEach",
    ]
    private static let mutatingMethods: Set<String> = [
        "toggle", "append", "remove", "removeAll", "removeLast", "removeFirst", "insert", "sort", "reverse",
    ]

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

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            guard ASTHelpers.inherits(from: "View", inheritanceClause: node.inheritanceClause),
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            var stateProps = Set<String>()
            var bodyDecls = [VariableDeclSyntax]()
            for member in node.memberBlock.members {
                guard let varDecl = member.decl.as(VariableDeclSyntax.self) else { continue }
                if StateMutationInBodyRule.stateWrappers.contains(where: { ASTHelpers.hasAttribute($0, in: varDecl.attributes) }) {
                    for binding in varDecl.bindings {
                        if let ident = binding.pattern.as(IdentifierPatternSyntax.self) {
                            stateProps.insert(ident.identifier.text)
                        }
                    }
                }
                if ASTHelpers.isViewBodyProperty(varDecl) {
                    bodyDecls.append(varDecl)
                }
            }

            guard !stateProps.isEmpty, !bodyDecls.isEmpty else { return .visitChildren }
            for bodyDecl in bodyDecls {
                let bodyVisitor = BodyMutationVisitor(file: file, metadata: metadata, stateProps: stateProps)
                bodyVisitor.walk(bodyDecl)
                findings.append(contentsOf: bodyVisitor.findings)
            }
            return .visitChildren
        }
    }

    private final class BodyMutationVisitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        let stateProps: Set<String>
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata, stateProps: Set<String>) {
            self.file = file
            self.metadata = metadata
            self.stateProps = stateProps
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
            // Only descend into synchronous view-builder container closures; skip event/action closures
            // like Button { ... }, .onAppear { ... }, .onChange { ... }, .task { ... }.
            if let call = enclosingFunctionCall(of: node) {
                let name = ASTHelpers.calleeName(call)
                if StateMutationInBodyRule.syncBuilderContainers.contains(name) {
                    return .visitChildren
                }
            }
            return .skipChildren
        }

        override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
            let elements = Array(node.elements)
            guard elements.count >= 3 else { return .visitChildren }
            for i in 1..<(elements.count - 1) {
                let isAssign = elements[i].is(AssignmentExprSyntax.self)
                    || (elements[i].as(BinaryOperatorExprSyntax.self).map {
                        ["+=", "-=", "*=", "/=", "%=", "&=", "|=", "^="].contains($0.operator.text)
                    } ?? false)
                guard isAssign else { continue }
                if let prop = rootStateProperty(of: elements[i - 1]) {
                    findings.append(file.makeFinding(
                        metadata: metadata,
                        node: node,
                        message: "State property `\(prop)` is mutated synchronously during `View.body` evaluation.",
                        fixSummary: "Compute derived values purely in `body` or move mutations into `.onChange` / `.task` / actions.",
                        fixSteps: [
                            "Remove direct assignments to `\(prop)` from `body`.",
                            "Update `\(prop)` inside a user action, `.onChange`, or `.task` instead.",
                        ]
                    ))
                }
            }
            return .visitChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
               StateMutationInBodyRule.mutatingMethods.contains(member.declName.baseName.text),
               let base = member.base,
               let prop = rootStateProperty(of: base)
            {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "Mutating method `.\(member.declName.baseName.text)()` called on state property `\(prop)` synchronously inside `View.body`.",
                    fixSummary: "Move mutations of `\(prop)` out of `View.body` into an action or `.onChange`.",
                    fixSteps: ["Trigger `\(prop).\(member.declName.baseName.text)()` inside an event handler rather than `body`."]
                ))
            }
            return .visitChildren
        }

        private func enclosingFunctionCall(of closure: ClosureExprSyntax) -> FunctionCallExprSyntax? {
            if let call = closure.parent?.as(FunctionCallExprSyntax.self) {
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

        private func rootStateProperty(of expr: ExprSyntax) -> String? {
            if let ref = expr.as(DeclReferenceExprSyntax.self) {
                let name = ref.baseName.text
                return stateProps.contains(name) ? name : nil
            }
            if let member = expr.as(MemberAccessExprSyntax.self), let base = member.base {
                if base.trimmedDescription == "self" {
                    let name = member.declName.baseName.text
                    return stateProps.contains(name) ? name : nil
                }
                return rootStateProperty(of: base)
            }
            if let sub = expr.as(SubscriptCallExprSyntax.self) {
                return rootStateProperty(of: sub.calledExpression)
            }
            return nil
        }
    }
}

// MARK: - 16. correctness/onappear-unmanaged-task

public struct OnAppearUnmanagedTaskRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "correctness/onappear-unmanaged-task",
        title: "Unmanaged Task launched inside .onAppear",
        category: .correctness,
        defaultSeverity: .warn,
        tags: ["swiftui", "concurrency"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["use-task-modifier"],
        recommendation: "Replace `.onAppear { Task { ... } }` with `.task { ... }` so SwiftUI cancels the task automatically on disappear.",
        explanation: "Launching an unstored `Task` inside `.onAppear` leaks running async work when the view disappears before completion."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["onAppear"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        guard file.content.contains("Task") else { return [] }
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
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "onAppear",
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            for closure in ASTHelpers.closures(of: node) {
                for item in closure.statements {
                    // Only flag bare unstored `Task { ... }` / `Task.detached { ... }` expressions.
                    guard let expr = item.item.as(ExprSyntax.self),
                          let call = expr.as(FunctionCallExprSyntax.self)
                    else { continue }
                    let q = ASTHelpers.qualifiedCallee(call)
                    if q == "Task" || q == "Task.detached" {
                        findings.append(file.makeFinding(
                            metadata: metadata,
                            node: call,
                            message: "`.onAppear` starts an untracked `\(q)` that is not cancelled when the view disappears.",
                            fixSummary: "Replace `.onAppear { Task { ... } }` with `.task { ... }`.",
                            fixSteps: [
                                "Use `.task { ... }` (or `.task(id: ...)`) so SwiftUI binds task cancellation to the view's lifecycle.",
                            ]
                        ))
                    }
                }
            }
            return .visitChildren
        }
    }
}
