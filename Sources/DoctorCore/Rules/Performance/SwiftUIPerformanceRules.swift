import Foundation
import SwiftSyntax

// MARK: - 1. performance/scrollview-eager-list

public struct ScrollViewEagerListRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/scrollview-eager-list",
        title: "ScrollView wraps eager VStack/HStack with ForEach",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["use-lazy-stack"],
        recommendation: "Replace VStack/HStack inside ScrollView with LazyVStack, LazyHStack, or List.",
        explanation: "A non-lazy VStack or HStack inside a ScrollView eagerly constructs every row of a ForEach upfront, inflating memory and frame render time as collections grow."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["ScrollView"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        guard file.content.contains("ForEach") else { return [] }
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
            guard ASTHelpers.calleeName(node) == "ScrollView", !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            for closure in ASTHelpers.closures(of: node) {
                if let eagerStack = findDirectEagerStackWithForEach(in: closure.statements) {
                    let stackName = ASTHelpers.calleeName(eagerStack)
                    let lazyReplacement = stackName == "HStack" ? "LazyHStack" : "LazyVStack"
                    findings.append(file.makeFinding(
                        metadata: metadata,
                        node: eagerStack,
                        message: "ScrollView wraps an eager \(stackName) containing ForEach, instantiating every off-screen row immediately.",
                        fixSummary: "Replace \(stackName) with \(lazyReplacement) or List.",
                        fixSteps: [
                            "Change `\(stackName)` inside `ScrollView` to `\(lazyReplacement)` (or migrate to `List`).",
                            "Ensure ForEach items have stable identifiers so lazy reuse preserves row state.",
                        ]
                    ))
                }
            }
            return .visitChildren
        }

        private func findDirectEagerStackWithForEach(in statements: CodeBlockItemListSyntax) -> FunctionCallExprSyntax? {
            for item in statements {
                guard let expr = item.item.as(ExprSyntax.self) else { continue }
                let root = ASTHelpers.rootExpressionInChain(of: expr)
                guard let call = root.as(FunctionCallExprSyntax.self) else { continue }
                let name = ASTHelpers.calleeName(call)
                if name == "VStack" || name == "HStack" {
                    for stackClosure in ASTHelpers.closures(of: call) {
                        if containsDirectForEach(in: stackClosure.statements) {
                            return call
                        }
                    }
                } else if name == "Group" {
                    for groupClosure in ASTHelpers.closures(of: call) {
                        if let nested = findDirectEagerStackWithForEach(in: groupClosure.statements) {
                            return nested
                        }
                    }
                }
            }
            return nil
        }

        private func containsDirectForEach(in statements: CodeBlockItemListSyntax) -> Bool {
            for item in statements {
                guard let expr = item.item.as(ExprSyntax.self) else { continue }
                let root = ASTHelpers.rootExpressionInChain(of: expr)
                if let call = root.as(FunctionCallExprSyntax.self), ASTHelpers.calleeName(call) == "ForEach" {
                    if isSmallConstantRangeForEach(call) {
                        continue
                    }
                    return true
                }
            }
            return false
        }

        /// Skips small fixed constant ranges such as `ForEach(0..<5, id: \.self)` (N <= 10).
        private func isSmallConstantRangeForEach(_ call: FunctionCallExprSyntax) -> Bool {
            guard let firstArg = call.arguments.first?.expression else { return false }
            let text = firstArg.trimmedDescription.replacingOccurrences(of: " ", with: "")
            if let range = text.range(of: #"^(\d+)(\.\.<|\.\.\.)(\d+)$"#, options: .regularExpression) {
                let matched = String(text[range])
                if let sep = matched.range(of: "..<") {
                    if let lo = Int(matched[..<sep.lowerBound]),
                       let hi = Int(matched[sep.upperBound...]),
                       hi >= lo && (hi - lo) <= 10
                    {
                        return true
                    }
                } else if let sep = matched.range(of: "...") {
                    if let lo = Int(matched[..<sep.lowerBound]),
                       let hi = Int(matched[sep.upperBound...]),
                       hi >= lo && (hi - lo + 1) <= 10
                    {
                        return true
                    }
                }
            }
            return false
        }
    }
}

// MARK: - 2. performance/foreach-nonconstant-views

public struct ForEachNonConstantViewsRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/foreach-nonconstant-views",
        title: "Non-constant view count directly inside lazy ForEach",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["wrap-foreach-content"],
        recommendation: "Wrap conditional content in a single view or pre-filter the collection before passing it to ForEach.",
        explanation: "A bare `if` condition or `AnyView` directly inside a ForEach within List, LazyVStack, LazyHStack, or Table forces SwiftUI to evaluate every element eagerly to count views."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["ForEach"] }

    private static let lazyContainers: Set<String> = [
        "List", "LazyVStack", "LazyHStack", "LazyVGrid", "LazyHGrid", "Table",
    ]

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var lazyDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = ASTHelpers.calleeName(node)
            if ForEachNonConstantViewsRule.lazyContainers.contains(name) {
                lazyDepth += 1
            } else if name == "ForEach", lazyDepth > 0, !ASTHelpers.isInsidePreview(node) {
                for closure in ASTHelpers.closures(of: node) {
                    inspectForEachBody(closure.statements)
                }
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if ForEachNonConstantViewsRule.lazyContainers.contains(ASTHelpers.calleeName(node)) {
                lazyDepth = max(0, lazyDepth - 1)
            }
        }

        private func inspectForEachBody(_ statements: CodeBlockItemListSyntax) {
            for item in statements {
                if let exprStmt = item.item.as(ExpressionStmtSyntax.self),
                   let ifExpr = exprStmt.expression.as(IfExprSyntax.self),
                   ifExpr.elseBody == nil
                {
                    reportConditional(ifExpr)
                } else if let ifExpr = item.item.as(IfExprSyntax.self), ifExpr.elseBody == nil {
                    reportConditional(ifExpr)
                } else if let expr = item.item.as(ExprSyntax.self) {
                    let root = ASTHelpers.rootExpressionInChain(of: expr)
                    if let call = root.as(FunctionCallExprSyntax.self), ASTHelpers.calleeName(call) == "AnyView" {
                        findings.append(file.makeFinding(
                            metadata: metadata,
                            node: call,
                            message: "AnyView directly inside a lazy ForEach defeats SwiftUI's constant-view optimization and structural identity.",
                            fixSummary: "Replace AnyView with a concrete view type or @ViewBuilder wrapper.",
                            fixSteps: [
                                "Extract row content into a dedicated View struct or @ViewBuilder helper.",
                                "Avoid returning AnyView from ForEach closures inside List or Lazy stacks.",
                            ]
                        ))
                    }
                }
            }
        }

        private func reportConditional(_ ifExpr: IfExprSyntax) {
            findings.append(file.makeFinding(
                metadata: metadata,
                node: ifExpr,
                message: "Unwrapped `if` without `else` directly inside a lazy ForEach can produce 0 or 1 views per element, forcing eager evaluation.",
                fixSummary: "Filter the data array before ForEach or wrap the row in a single container view.",
                fixSteps: [
                    "Pre-filter the collection in your model/computed property instead of filtering with `if` inside `ForEach`.",
                    "If conditional content is required per row, wrap it inside a dedicated row `View` struct.",
                ]
            ))
        }
    }
}

// MARK: - 3. performance/anyview-type-erasure

public struct AnyViewTypeErasureRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/anyview-type-erasure",
        title: "AnyView type erasure in SwiftUI view hierarchy",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["replace-anyview"],
        recommendation: "Replace AnyView with @ViewBuilder, Group, or generic view types.",
        explanation: "Wrapping views in AnyView hides their static type from SwiftUI, preventing efficient diffing and resetting child @State on updates."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["AnyView"] }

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
            guard ASTHelpers.calleeName(node) == "AnyView", !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "AnyView erases static view identity and forces SwiftUI to rebuild subtrees instead of diffing them.",
                fixSummary: "Use @ViewBuilder, Group, or generic view composition instead of AnyView.",
                fixSteps: [
                    "Annotate helper methods/properties with `@ViewBuilder` and return `some View`.",
                    "Replace `AnyView(...)` wrappers with `Group` or switch/if branches directly.",
                ]
            ))
            return .visitChildren
        }
    }
}

// MARK: - 4. performance/expensive-alloc-in-body

public struct ExpensiveAllocInBodyRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/expensive-alloc-in-body",
        title: "Expensive formatter or codec allocated in render path",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["swiftui", "memory"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["hoist-allocation"],
        recommendation: "Hoist formatters, codecs, and regular expressions to static properties or use FormatStyle (.formatted).",
        explanation: "Allocating DateFormatter, NumberFormatter, ISO8601DateFormatter, ByteCountFormatter, JSONDecoder, JSONEncoder, or NSRegularExpression inside View.body, ForEach, or cellForRowAt runs repeatedly during scrolling and layout."
    )

    public init() {}

    private static let expensiveTypes: Set<String> = [
        "DateFormatter",
        "NumberFormatter",
        "ISO8601DateFormatter",
        "ByteCountFormatter",
        "JSONDecoder",
        "JSONEncoder",
        "NSRegularExpression",
    ]

    public var requiredSubstrings: [String] {
        Array(Self.expensiveTypes)
    }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var hotDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
            if ASTHelpers.isViewBodyProperty(node) {
                hotDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            if ASTHelpers.isViewBodyProperty(node) {
                hotDepth = max(0, hotDepth - 1)
            }
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            let sig = node.signature.parameterClause.parameters.map { $0.firstName.text }.joined(separator: ":")
            let name = node.name.text
            if sig.contains("cellForRowAt") || sig.contains("cellForItemAt")
                || name == "cellForRowAt" || name == "cellForItemAt"
                || ASTHelpers.hasAttribute("ViewBuilder", in: node.attributes)
            {
                hotDepth += 1
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            let sig = node.signature.parameterClause.parameters.map { $0.firstName.text }.joined(separator: ":")
            let name = node.name.text
            if sig.contains("cellForRowAt") || sig.contains("cellForItemAt")
                || name == "cellForRowAt" || name == "cellForItemAt"
                || ASTHelpers.hasAttribute("ViewBuilder", in: node.attributes)
            {
                hotDepth = max(0, hotDepth - 1)
            }
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let callee = ASTHelpers.calleeName(node)
            if callee == "ForEach" {
                hotDepth += 1
                return .visitChildren
            }
            guard hotDepth > 0,
                  ExpensiveAllocInBodyRule.expensiveTypes.contains(callee),
                  !ASTHelpers.isInsidePreview(node),
                  !isInsideStaticInitializer(node)
            else {
                return .visitChildren
            }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "\(callee)() is allocated inside a view render path, causing repeated expensive setup on every redraw.",
                fixSummary: "Hoist \(callee) to a `static let` property or use `.formatted(...)` / `FormatStyle`.",
                fixSteps: [
                    "Move `\(callee)()` to a cached `static let` property (or Swift's `FormatStyle` API for Date/Number formatting).",
                    "Reuse the shared instance instead of re-creating it per render.",
                ]
            ))
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if ASTHelpers.calleeName(node) == "ForEach" {
                hotDepth = max(0, hotDepth - 1)
            }
        }

        private func isInsideStaticInitializer(_ node: some SyntaxProtocol) -> Bool {
            var current = node.parent
            while let parent = current {
                if let varDecl = parent.as(VariableDeclSyntax.self) {
                    if varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) {
                        return true
                    }
                }
                current = parent.parent
            }
            return false
        }
    }
}

// MARK: - 5. performance/geometry-reader-overuse

public struct GeometryReaderOveruseRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "performance/geometry-reader-overuse",
        title: "GeometryReader wrapping large subtree or scroll cell",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["swiftui"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["replace-geometry-reader"],
        recommendation: "Prefer the Layout protocol, containerRelativeFrame, or .onGeometryChange over GeometryReader.",
        explanation: "GeometryReader participates eagerly in layout and can trigger per-frame invalidation cascades when placed inside scrolling cells or wrapped around large view hierarchies."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["GeometryReader"] }

    private static let scrollContainers: Set<String> = [
        "ScrollView", "List", "ForEach", "LazyVStack", "LazyHStack", "LazyVGrid", "LazyHGrid",
    ]

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var scrollDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = ASTHelpers.calleeName(node)
            if GeometryReaderOveruseRule.scrollContainers.contains(name) {
                scrollDepth += 1
            } else if name == "GeometryReader", !ASTHelpers.isInsidePreview(node) {
                let span = file.lineSpan(of: node)
                let wrapsScrollOrList = node.trimmedDescription.contains("ScrollView")
                    || node.trimmedDescription.contains("List")
                    || node.trimmedDescription.contains("ForEach")

                if scrollDepth > 0 || span >= 20 || wrapsScrollOrList {
                    let detail = scrollDepth > 0
                        ? "GeometryReader is placed inside a scrolling container/cell, causing layout invalidation during scroll."
                        : "GeometryReader wraps a large view subtree (\(span) lines), risking broad layout invalidation."
                    findings.append(file.makeFinding(
                        metadata: metadata,
                        node: node,
                        message: detail,
                        fixSummary: "Use `.onGeometryChange`, `.containerRelativeFrame`, or a custom `Layout` instead of GeometryReader.",
                        fixSteps: [
                            "Replace size observation with `.onGeometryChange(for:of:action:)` when targeting iOS 16+ / macOS 13+.",
                            "For proportional sizing, prefer `.containerRelativeFrame` or a custom `Layout` implementation.",
                        ]
                    ))
                }
            }
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if GeometryReaderOveruseRule.scrollContainers.contains(ASTHelpers.calleeName(node)) {
                scrollDepth = max(0, scrollDepth - 1)
            }
        }
    }
}
