import Foundation
import SwiftSyntax

// MARK: - 26. architecture/exported-import

public struct ExportedImportRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "architecture/exported-import",
        title: "@_exported import leaks transitive module dependency",
        category: .architecture,
        defaultSeverity: .warn,
        tags: ["modularity"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["remove-exported-import"],
        recommendation: "Replace `@_exported import` with regular `import` statements in consuming files or expose narrow wrapper types.",
        explanation: "`@_exported import` uses an underscored compiler attribute that re-exports an entire dependency across module boundaries, coupling downstream consumers and widening incremental rebuild blast radius."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["@_exported"] }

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

        override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
            guard ASTHelpers.hasAttribute("_exported", in: node.attributes) else {
                return .visitChildren
            }
            // Skip platform-compatibility shims guarded by `#if canImport(...)` (e.g. `#if canImport(FoundationNetworking)`).
            if Self.isInsideCanImportBlock(node) {
                return .visitChildren
            }
            let moduleName = node.path.trimmedDescription
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`@_exported import \(moduleName)` re-exports all symbols of `\(moduleName)` into every downstream consumer of this module.",
                fixSummary: "Change `@_exported import \(moduleName)` to `import \(moduleName)` and import `\(moduleName)` explicitly where used.",
                fixSteps: [
                    "Replace `@_exported import \(moduleName)` with `import \(moduleName)`.",
                    "Add explicit `import \(moduleName)` statements in downstream files that reference its symbols.",
                ]
            ))
            return .visitChildren
        }

        private static func isInsideCanImportBlock(_ node: some SyntaxProtocol) -> Bool {
            var current = node.parent
            while let parent = current {
                if let clause = parent.as(IfConfigClauseSyntax.self),
                   let cond = clause.condition?.trimmedDescription,
                   cond.contains("canImport(")
                {
                    return true
                }
                current = parent.parent
            }
            return false
        }
    }
}

// MARK: - 27. architecture/giant-view-or-function

public struct GiantViewOrFunctionRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "architecture/giant-view-or-function",
        title: "Oversized SwiftUI View.body or high-complexity function",
        category: .architecture,
        defaultSeverity: .warn,
        tags: ["complexity", "swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["extract-subview-or-helper"],
        recommendation: "Extract subviews into dedicated View structs or split complex functions into focused helpers.",
        explanation: "Very large SwiftUI View bodies (> 120 lines or > 8 nesting levels) and functions with high cyclomatic complexity (> 15) or length (> 100 lines) slow Swift type-checking, hurt readability, and widen SwiftUI invalidation scopes."
    )

    public init() {}

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(
            file: file,
            metadata: metadata,
            maxViewLines: config.thresholds.giantViewLines,
            maxComplexity: config.thresholds.highComplexity
        )
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        let maxViewLines: Int
        let maxComplexity: Int
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata, maxViewLines: Int, maxComplexity: Int) {
            self.file = file
            self.metadata = metadata
            self.maxViewLines = maxViewLines
            self.maxComplexity = maxComplexity
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
            guard ASTHelpers.isViewBodyProperty(node), !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            let span = file.lineSpan(of: node)
            let depth = ViewNestingMeasure.maxNestingDepth(in: node)
            if span > maxViewLines || depth > 8 {
                let reason = span > maxViewLines
                    ? "`View.body` spans \(span) lines (threshold \(maxViewLines)), widening SwiftUI diffing and slowing type-checking."
                    : "`View.body` reaches nesting depth \(depth) (threshold 8), increasing type-checker complexity."
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: reason,
                    fixSummary: "Split sections of `body` into smaller child `View` structs.",
                    fixSteps: [
                        "Extract logical UI sections into dedicated `struct ...View: View` types.",
                        "Pass only the narrow data each child view reads so SwiftUI can skip unchanged subtrees.",
                    ]
                ))
            }
            return .skipChildren
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            guard let body = node.body, !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            let span = file.lineSpan(of: node)
            let complexity = ComplexityCounter.cyclomaticComplexity(of: body)
            if complexity > maxComplexity || span > 100 {
                let name = node.name.text
                let reason: String
                if complexity > maxComplexity {
                    reason = "Function `\(name)` has cyclomatic complexity \(complexity) (threshold \(maxComplexity)) across \(span) lines."
                } else {
                    reason = "Function `\(name)` spans \(span) lines (threshold 100) with cyclomatic complexity \(complexity)."
                }
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: reason,
                    fixSummary: "Decompose `\(name)` into smaller, single-responsibility helper functions.",
                    fixSteps: [
                        "Extract independent branches or stages of `\(name)` into named private helpers.",
                    ]
                ))
            }
            return .visitChildren
        }
    }

    private final class ViewNestingMeasure: SyntaxVisitor {
        var current = 0
        var best = 0

        static func maxNestingDepth(in node: some SyntaxProtocol) -> Int {
            let m = ViewNestingMeasure()
            m.walk(node)
            return m.best
        }

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
            current += 1
            if current > best { best = current }
            return .visitChildren
        }

        override func visitPost(_ node: ClosureExprSyntax) {
            current = max(0, current - 1)
        }
    }

    private final class ComplexityCounter: SyntaxVisitor {
        var complexity = 1

        static func cyclomaticComplexity(of body: CodeBlockSyntax) -> Int {
            let counter = ComplexityCounter()
            counter.walk(body)
            return counter.complexity
        }

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
            complexity += 1
            return .visitChildren
        }
        override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
            complexity += 1
            return .visitChildren
        }
        override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
            complexity += 1
            return .visitChildren
        }
        override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
            complexity += 1
            return .visitChildren
        }
        override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
            complexity += 1
            return .visitChildren
        }
        override func visit(_ node: SwitchCaseSyntax) -> SyntaxVisitorContinueKind {
            if case .case = node.label {
                complexity += 1
            }
            return .visitChildren
        }
        override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
            complexity += 1
            return .visitChildren
        }
        override func visit(_ node: TernaryExprSyntax) -> SyntaxVisitorContinueKind {
            complexity += 1
            return .visitChildren
        }
        override func visit(_ node: BinaryOperatorExprSyntax) -> SyntaxVisitorContinueKind {
            let op = node.operator.text
            if op == "&&" || op == "||" || op == "??" {
                complexity += 1
            }
            return .visitChildren
        }
    }
}

// MARK: - 28. architecture/global-mutable-state

public struct GlobalMutableStateRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "architecture/global-mutable-state",
        title: "Unisolated global or static mutable state",
        category: .architecture,
        defaultSeverity: .warn,
        tags: ["modularity", "swift6"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["isolate-or-inject-state"],
        recommendation: "Inject dependencies explicitly or isolate shared mutable state inside an actor or @MainActor.",
        explanation: "Top-level `var` and `static var` mutable stored properties outside an actor or `@MainActor` create hidden global coupling, break test isolation, and cause data races under Swift 6 strict concurrency."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["var "] }

    private static let protocolMetadataStaticNames: Set<String> = [
        "previews",
        // GRDB TableRecord / FetchableRecord / PersistableRecord metadata
        "databaseTableName", "databaseSelection", "databaseColumnDecodingStrategy",
        "databaseColumnEncodingStrategy", "databaseDateEncodingStrategy",
        "databaseDateDecodingStrategy", "databaseUUIDEncodingStrategy",
        "persistenceConflictPolicy", "databaseJSONDecoder", "databaseJSONEncoder",
        // SwiftUI PreferenceKey / EnvironmentKey / FocusedValueKey / TransactionKey / LayoutValueKey
        "defaultValue",
        // DependencyKey / TestDependencyKey
        "liveValue", "testValue", "previewValue",
        // AppIntents / Transferable / NSSecureCoding / NSItemProvider / SwiftData
        "title", "description", "openAppWhenRun", "authenticationPolicy",
        "typeDisplayRepresentation", "defaultDisplayRepresentation", "parameterSummary",
        "supportsSecureCoding", "readableTypeIdentifiersForItemProvider",
        "writableTypeIdentifiersForItemProvider", "transferRepresentation",
        "versionIdentifier", "models", "stages",
    ]

    private static let metadataProtocols: Set<String> = [
        "PreferenceKey", "EnvironmentKey", "FocusedValueKey", "TransactionKey", "LayoutValueKey",
        "TableRecord", "FetchableRecord", "PersistableRecord", "MutablePersistableRecord",
        "DependencyKey", "TestDependencyKey", "AppIntent", "AppEntity", "AppShortcutsProvider",
        "Transferable", "VersionedSchema", "SchemaMigrationPlan",
    ]

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var typeDepth = 0
        var isolatedDepth = 0
        var metadataProtocolDepth = 0
        var functionDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        private func conformsToMetadataProtocol(_ clause: InheritanceClauseSyntax?) -> Bool {
            guard let clause else { return false }
            return GlobalMutableStateRule.metadataProtocols.contains {
                ASTHelpers.inherits(from: $0, inheritanceClause: clause)
            }
        }

        override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
            typeDepth += 1
            isolatedDepth += 1
            return .visitChildren
        }

        override func visitPost(_ node: ActorDeclSyntax) {
            typeDepth = max(0, typeDepth - 1)
            isolatedDepth = max(0, isolatedDepth - 1)
        }

        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
            typeDepth += 1
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth += 1 }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth += 1 }
            return .visitChildren
        }

        override func visitPost(_ node: ClassDeclSyntax) {
            typeDepth = max(0, typeDepth - 1)
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth = max(0, isolatedDepth - 1) }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth = max(0, metadataProtocolDepth - 1) }
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            typeDepth += 1
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth += 1 }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth += 1 }
            return .visitChildren
        }

        override func visitPost(_ node: StructDeclSyntax) {
            typeDepth = max(0, typeDepth - 1)
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth = max(0, isolatedDepth - 1) }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth = max(0, metadataProtocolDepth - 1) }
        }

        override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
            typeDepth += 1
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth += 1 }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth += 1 }
            return .visitChildren
        }

        override func visitPost(_ node: EnumDeclSyntax) {
            typeDepth = max(0, typeDepth - 1)
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth = max(0, isolatedDepth - 1) }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth = max(0, metadataProtocolDepth - 1) }
        }

        override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
            typeDepth += 1
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth += 1 }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth += 1 }
            return .visitChildren
        }

        override func visitPost(_ node: ExtensionDeclSyntax) {
            typeDepth = max(0, typeDepth - 1)
            if ASTHelpers.hasAttribute("MainActor", in: node.attributes) { isolatedDepth = max(0, isolatedDepth - 1) }
            if conformsToMetadataProtocol(node.inheritanceClause) { metadataProtocolDepth = max(0, metadataProtocolDepth - 1) }
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            functionDepth += 1
            return .visitChildren
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            functionDepth = max(0, functionDepth - 1)
        }

        override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
            guard functionDepth == 0,
                  node.bindingSpecifier.tokenKind == .keyword(.var),
                  !ASTHelpers.isComputedProperty(node),
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            // Allow explicitly isolated or task-local globals.
            if isolatedDepth > 0
                || ASTHelpers.hasAttribute("MainActor", in: node.attributes)
                || ASTHelpers.hasAttribute("TaskLocal", in: node.attributes)
            {
                return .visitChildren
            }

            let isStaticOrClass = node.modifiers.contains {
                $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
            }
            let isTopLevel = (typeDepth == 0)

            guard isTopLevel || isStaticOrClass else { return .visitChildren }

            // Ignore protocol-required static metadata properties (e.g. GRDB databaseTableName, SwiftUI defaultValue).
            let names = node.bindings.map { $0.pattern.trimmedDescription }
            if isStaticOrClass && (metadataProtocolDepth > 0 || names.allSatisfy { GlobalMutableStateRule.protocolMetadataStaticNames.contains($0) }) {
                return .visitChildren
            }

            let kindLabel = isTopLevel ? "Top-level `var`" : "`static var`"
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "\(kindLabel) `\(names.joined(separator: ", "))` defines unisolated mutable global state.",
                fixSummary: "Make it immutable (`let`), isolate it on `@MainActor`/an `actor`, or inject it as a dependency.",
                fixSteps: [
                    "Prefer dependency injection over shared mutable singletons.",
                    "If process-wide state is necessary, isolate it in an `actor`, `@MainActor`, or `@TaskLocal`.",
                ]
            ))
            return .visitChildren
        }
    }
}

// MARK: - 29. architecture/deprecated-apple-api

public struct DeprecatedAppleAPIRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "architecture/deprecated-apple-api",
        title: "Deprecated Apple API used in active code",
        category: .architecture,
        defaultSeverity: .warn,
        tags: ["deprecation"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["migrate-deprecated-api"],
        recommendation: "Migrate deprecated Apple APIs (NavigationView, PreviewProvider on iOS 17+, UIScreen.main, UIApplication.shared.keyWindow, UIWebView) to their modern replacements.",
        explanation: "Deprecated Apple APIs miss modern lifecycle, multitasking, and security improvements and can cause App Store review rejections (e.g. UIWebView) or broken layouts on multi-scene iPadOS/visionOS."
    )

    public init() {}

    public var requiredSubstrings: [String] {
        ["NavigationView", "PreviewProvider", "UIScreen.main", "keyWindow", "UIWebView"]
    }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let supportsModernPreviewMacro: Bool = {
            if let ios = file.deploymentTargetIOS, ios < 17.0 { return false }
            if let mac = file.deploymentTargetMacOS, mac < 14.0 { return false }
            return true
        }()
        let visitor = Visitor(
            file: file,
            metadata: metadata,
            flagPreviewProvider: supportsModernPreviewMacro
        )
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        let flagPreviewProvider: Bool
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata, flagPreviewProvider: Bool) {
            self.file = file
            self.metadata = metadata
            self.flagPreviewProvider = flagPreviewProvider
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = ASTHelpers.calleeName(node)
            if name == "NavigationView", file.importsSwiftUI, !ASTHelpers.isInsidePreview(node) {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`NavigationView` is deprecated and lacks programmatic path navigation.",
                    fixSummary: "Migrate `NavigationView` to `NavigationStack` or `NavigationSplitView`.",
                    fixSteps: ["Replace `NavigationView { ... }` with `NavigationStack { ... }` (or `NavigationSplitView` for multi-column layouts)."]
                ))
            } else if name == "UIWebView" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`UIWebView` is deprecated and rejected by App Store Connect.",
                    fixSummary: "Replace `UIWebView` with `WKWebView` from `WebKit`.",
                    fixSteps: ["Import `WebKit` and migrate `UIWebView` usages to `WKWebView`."]
                ))
            }
            return .visitChildren
        }

        override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
            if node.name.text == "UIWebView" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`UIWebView` is deprecated and rejected by App Store Connect.",
                    fixSummary: "Replace `UIWebView` with `WKWebView` from `WebKit`.",
                    fixSteps: ["Import `WebKit` and migrate `UIWebView` usages to `WKWebView`."]
                ))
            }
            return .visitChildren
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            if flagPreviewProvider,
               ASTHelpers.inherits(from: "PreviewProvider", inheritanceClause: node.inheritanceClause)
            {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`PreviewProvider` is superseded by the `#Preview` macro on iOS 17+ / macOS 14+.",
                    fixSummary: "Replace `PreviewProvider` struct with `#Preview { ... }`.",
                    fixSteps: ["Convert `struct ..._Previews: PreviewProvider` to `#Preview { ... }`."]
                ))
            }
            return .visitChildren
        }

        override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
            let full = node.trimmedDescription
            if full == "UIScreen.main" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`UIScreen.main` is deprecated in iOS 16+ and breaks multi-scene/Stage Manager layouts.",
                    fixSummary: "Read screen/size from `windowScene.screen`, `traitCollection`, or SwiftUI container geometry.",
                    fixSteps: ["Replace `UIScreen.main` with scene-scoped `view.window?.windowScene?.screen` or SwiftUI `.containerRelativeFrame`."]
                ))
            } else if full.hasSuffix("UIApplication.shared.keyWindow") || full == "UIApplication.shared.keyWindow" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`UIApplication.shared.keyWindow` is deprecated since iOS 13 and incompatible with multi-scene apps.",
                    fixSummary: "Query active `UIWindowScene` windows via `connectedScenes`.",
                    fixSteps: ["Use `UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\\.windows).first(where: \\.isKeyWindow)`."]
                ))
            }
            return .visitChildren
        }
    }
}
