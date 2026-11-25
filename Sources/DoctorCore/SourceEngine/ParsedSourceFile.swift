import Foundation
import SwiftParser
import SwiftSyntax

/// A single parsed Swift source file shared across all AST rules in a single pass.
public final class ParsedSourceFile: @unchecked Sendable {
    public let path: String
    public let displayPath: String
    public let content: String
    public let contentHash: String
    public let lines: [String]
    public let fileContext: FileContext
    public let moduleIDs: [ModuleID]
    public let primaryTarget: String?
    public let deploymentTargetIOS: Double?
    public let deploymentTargetMacOS: Double?
    public let inlineDisables: InlineDisableMap
    public let syntaxTree: SourceFileSyntax
    public let locationConverter: SourceLocationConverter
    public let imports: Set<String>
    public let exportedImports: Set<String>
    public let previewLineRanges: [ClosedRange<Int>]
    public let requiredReasonAPIs: Set<RequiredReasonAPICategory>

    public init(
        path: String,
        displayPath: String,
        content: String,
        fileContext: FileContext,
        moduleIDs: [ModuleID] = [],
        primaryTarget: String? = nil,
        deploymentTargetIOS: Double? = nil,
        deploymentTargetMacOS: Double? = nil
    ) {
        self.path = path
        self.displayPath = displayPath
        self.content = content
        self.contentHash = SHA256.hexDigest(of: content)
        self.lines = content.components(separatedBy: "\n")
        self.fileContext = fileContext
        self.moduleIDs = moduleIDs
        self.primaryTarget = primaryTarget
        self.deploymentTargetIOS = deploymentTargetIOS
        self.deploymentTargetMacOS = deploymentTargetMacOS
        self.inlineDisables = InlineDisableMap.parse(lines: self.lines)
        let tree = Parser.parse(source: content)
        self.syntaxTree = tree
        let converter = SourceLocationConverter(fileName: displayPath, tree: tree)
        self.locationConverter = converter
        let extracted = Self.extractImports(from: tree)
        self.imports = extracted.all
        self.exportedImports = extracted.exported
        self.previewLineRanges = Self.extractPreviewLineRanges(from: tree, converter: converter)
        self.requiredReasonAPIs = RequiredReasonAPIDetector.detect(in: content, imports: self.imports)
    }

    /// Returns true if 1-based `line` sits inside a `#Preview { ... }` block or `PreviewProvider` struct.
    public func isInPreviewBlock(line: Int) -> Bool {
        previewLineRanges.contains { $0.contains(line) }
    }

    public var importsSwiftUI: Bool { imports.contains("SwiftUI") }
    public var importsUIKit: Bool { imports.contains("UIKit") }
    public var importsAppKit: Bool { imports.contains("AppKit") }

    /// 1-based `(line, column, endLine)` for any syntax node.
    public func location(of node: some SyntaxProtocol) -> (line: Int, column: Int, endLine: Int) {
        let start = locationConverter.location(for: node.positionAfterSkippingLeadingTrivia)
        let end = locationConverter.location(for: node.endPositionBeforeTrailingTrivia)
        return (line: start.line, column: start.column, endLine: max(start.line, end.line))
    }

    /// Number of source lines spanned by a syntax node (inclusive).
    public func lineSpan(of node: some SyntaxProtocol) -> Int {
        let loc = location(of: node)
        return max(1, loc.endLine - loc.line + 1)
    }

    public func lineText(at line: Int) -> String {
        guard line >= 1 && line <= lines.count else { return "" }
        return lines[line - 1]
    }

    /// Constructs a deterministic, file-level `Finding` matching the spec's ID/fingerprint schema.
    public func makeFinding(
        metadata: RuleMetadata,
        node: some SyntaxProtocol,
        severity: Severity? = nil,
        confidence: Confidence? = nil,
        title: String? = nil,
        message: String,
        help: String? = nil,
        fixKind: String? = nil,
        fixSummary: String? = nil,
        fixSteps: [String] = [],
        evidence: JSONValue? = nil,
        notScoredReason: String? = nil
    ) -> Finding {
        let loc = location(of: node)
        return makeFinding(
            metadata: metadata,
            line: loc.line,
            column: loc.column,
            endLine: loc.endLine,
            severity: severity,
            confidence: confidence,
            title: title,
            message: message,
            help: help,
            fixKind: fixKind,
            fixSummary: fixSummary,
            fixSteps: fixSteps,
            evidence: evidence,
            notScoredReason: notScoredReason
        )
    }

    public func makeFinding(
        metadata: RuleMetadata,
        line: Int,
        column: Int,
        endLine: Int? = nil,
        severity: Severity? = nil,
        confidence: Confidence? = nil,
        title: String? = nil,
        message: String,
        help: String? = nil,
        fixKind: String? = nil,
        fixSummary: String? = nil,
        fixSteps: [String] = [],
        evidence: JSONValue? = nil,
        notScoredReason: String? = nil
    ) -> Finding {
        let snippet = lineText(at: line).trimmingCharacters(in: .whitespacesAndNewlines)
        let fp = String(SHA256.hexDigest(of: "\(metadata.id)\n\(displayPath)\n\(snippet)\n\(line):\(column)").prefix(16))
        let id = "\(displayPath)::\(line):\(column)::\(metadata.id)::\(fp.prefix(8))"
        let finalEndLine = endLine ?? line
        return Finding(
            id: id,
            fingerprint: fp,
            rule: metadata.id,
            severity: severity ?? metadata.defaultSeverity,
            category: metadata.category,
            tags: metadata.tags,
            scopeKind: .fileLevel,
            fileContext: fileContext,
            filePath: displayPath,
            line: line,
            column: column,
            endLine: finalEndLine,
            target: primaryTarget,
            title: title ?? metadata.title,
            message: message,
            help: help ?? metadata.recommendation,
            confidence: confidence ?? metadata.confidence,
            evidence: evidence,
            notScoredReason: notScoredReason,
            fix: FindingFix(
                kind: fixKind ?? (metadata.fixKinds.first ?? "manual"),
                summary: fixSummary ?? metadata.recommendation,
                steps: fixSteps
            ),
            locations: ["\(displayPath):\(line)"]
        )
    }

    private static func extractImports(from tree: SourceFileSyntax) -> (all: Set<String>, exported: Set<String>) {
        var all = Set<String>()
        var exported = Set<String>()
        for statement in tree.statements {
            if let importDecl = statement.item.as(ImportDeclSyntax.self),
               let first = importDecl.path.first
            {
                let name = first.name.text
                all.insert(name)
                if ASTHelpers.hasAttribute("_exported", in: importDecl.attributes) {
                    exported.insert(name)
                }
            } else if let ifConfig = statement.item.as(IfConfigDeclSyntax.self) {
                extractImportsFromIfConfig(ifConfig, into: &all, exported: &exported)
            }
        }
        return (all, exported)
    }

    private static func extractImportsFromIfConfig(
        _ decl: IfConfigDeclSyntax,
        into all: inout Set<String>,
        exported: inout Set<String>
    ) {
        for clause in decl.clauses {
            if case let .statements(stmts) = clause.elements {
                for item in stmts {
                    if let importDecl = item.item.as(ImportDeclSyntax.self),
                       let first = importDecl.path.first
                    {
                        let name = first.name.text
                        all.insert(name)
                        if ASTHelpers.hasAttribute("_exported", in: importDecl.attributes) {
                            exported.insert(name)
                        }
                    } else if let nested = item.item.as(IfConfigDeclSyntax.self) {
                        extractImportsFromIfConfig(nested, into: &all, exported: &exported)
                    }
                }
            }
        }
    }

    private static func extractPreviewLineRanges(
        from tree: SourceFileSyntax,
        converter: SourceLocationConverter
    ) -> [ClosedRange<Int>] {
        final class PreviewRangeVisitor: SyntaxVisitor {
            let converter: SourceLocationConverter
            var ranges = [ClosedRange<Int>]()

            init(converter: SourceLocationConverter) {
                self.converter = converter
                super.init(viewMode: .sourceAccurate)
            }

            override func visit(_ node: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind {
                if node.macroName.text == "Preview" {
                    record(node)
                    return .skipChildren
                }
                return .visitChildren
            }

            override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
                if node.macroName.text == "Preview" {
                    record(node)
                    return .skipChildren
                }
                return .visitChildren
            }

            override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
                if ASTHelpers.inherits(from: "PreviewProvider", inheritanceClause: node.inheritanceClause) {
                    record(node)
                    return .skipChildren
                }
                return .visitChildren
            }

            private func record(_ node: some SyntaxProtocol) {
                let start = converter.location(for: node.positionAfterSkippingLeadingTrivia).line
                let end = converter.location(for: node.endPositionBeforeTrailingTrivia).line
                ranges.append(start...max(start, end))
            }
        }

        let visitor = PreviewRangeVisitor(converter: converter)
        visitor.walk(tree)
        return visitor.ranges
    }
}

/// Apple Required Reason API categories enforced via `PrivacyInfo.xcprivacy` (TN3183).
public enum RequiredReasonAPICategory: String, CaseIterable, Hashable, Sendable, Codable {
    case userDefaults = "NSPrivacyAccessedAPICategoryUserDefaults"
    case fileTimestamp = "NSPrivacyAccessedAPICategoryFileTimestamp"
    case systemBootTime = "NSPrivacyAccessedAPICategorySystemBootTime"
    case diskSpace = "NSPrivacyAccessedAPICategoryDiskSpace"
    case activeKeyboards = "NSPrivacyAccessedAPICategoryActiveKeyboards"

    public var displayName: String {
        switch self {
        case .userDefaults: return "UserDefaults"
        case .fileTimestamp: return "File timestamp"
        case .systemBootTime: return "System boot time"
        case .diskSpace: return "Disk space"
        case .activeKeyboards: return "Active keyboards"
        }
    }
}

/// Fast lexical detector for Apple Required Reason APIs used by `security/missing-privacy-manifest`.
public enum RequiredReasonAPIDetector {
    public static func detect(in content: String, imports: Set<String>) -> Set<RequiredReasonAPICategory> {
        var categories = Set<RequiredReasonAPICategory>()
        if content.contains("UserDefaults") || content.contains("@AppStorage") || content.contains("NSUserDefaults") {
            categories.insert(.userDefaults)
        }
        if content.contains("creationDateKey") || content.contains("contentModificationDateKey")
            || content.contains("attributeModificationDateKey")
            || content.contains("FileAttributeKey.creationDate") || content.contains("FileAttributeKey.modificationDate")
            || content.contains("NSFileCreationDate") || content.contains("NSFileModificationDate")
            || content.contains("getattrlist(") || content.contains("fgetattrlist(")
            || content.contains("getattrlistbulk(")
            || content.range(of: #"\b(?:l|f)?stat(?:at)?\("#, options: .regularExpression) != nil
        {
            categories.insert(.fileTimestamp)
        }
        if content.contains("systemUptime") || content.contains("mach_absolute_time") {
            categories.insert(.systemBootTime)
        }
        if content.contains("volumeAvailableCapacityKey") || content.contains("volumeTotalCapacityKey")
            || content.contains("volumeAvailableCapacityForImportantUsageKey")
            || content.contains("volumeAvailableCapacityForOpportunisticUsageKey")
            || content.contains("systemFreeSize") || content.contains("systemSize")
            || content.contains("statfs(") || content.contains("statvfs(")
        {
            categories.insert(.diskSpace)
        }
        if content.contains("activeInputModes") {
            categories.insert(.activeKeyboards)
        }
        _ = imports
        return categories
    }
}

/// Shared AST inspection utilities used across source rules.
public enum ASTHelpers {
    /// Returns the simple base name of a function call (`ForEach`, `ScrollView`, `addObserver`, etc.).
    public static func calleeName(_ call: FunctionCallExprSyntax) -> String {
        if let decl = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            return decl.baseName.text
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName.text
        }
        if let generic = call.calledExpression.as(GenericSpecializationExprSyntax.self) {
            if let decl = generic.expression.as(DeclReferenceExprSyntax.self) {
                return decl.baseName.text
            }
            if let member = generic.expression.as(MemberAccessExprSyntax.self) {
                return member.declName.baseName.text
            }
        }
        return call.calledExpression.trimmedDescription
    }

    /// Returns the full dotted call description stripped of whitespace (e.g. `Font.system`, `DispatchQueue.main.sync`).
    public static func qualifiedCallee(_ call: FunctionCallExprSyntax) -> String {
        call.calledExpression.trimmedDescription
    }

    /// Checks whether a type declaration inherits from a named protocol or superclass (e.g. `View`, `UIViewController`).
    public static func inherits(from typeName: String, inheritanceClause: InheritanceClauseSyntax?) -> Bool {
        guard let clause = inheritanceClause else { return false }
        for inherited in clause.inheritedTypes {
            let text = inherited.type.trimmedDescription
            if text == typeName || text.hasSuffix(".\(typeName)") {
                return true
            }
        }
        return false
    }

    /// Checks whether an attribute list contains an attribute with the given name (e.g. `MainActor`, `ViewBuilder`, `ObservedObject`).
    public static func hasAttribute(_ name: String, in attributes: AttributeListSyntax) -> Bool {
        for element in attributes {
            if case let .attribute(attr) = element {
                let text = attr.attributeName.trimmedDescription
                if text == name || text.hasSuffix(".\(name)") {
                    return true
                }
            }
        }
        return false
    }

    /// Returns whether a node sits inside a `#Preview` macro expansion or a `PreviewProvider` struct.
    public static func isInsidePreview(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let parent = current {
            if let macro = parent.as(MacroExpansionExprSyntax.self), macro.macroName.text == "Preview" {
                return true
            }
            if let macroDecl = parent.as(MacroExpansionDeclSyntax.self), macroDecl.macroName.text == "Preview" {
                return true
            }
            if let structDecl = parent.as(StructDeclSyntax.self),
               inherits(from: "PreviewProvider", inheritanceClause: structDecl.inheritanceClause)
            {
                return true
            }
            current = parent.parent
        }
        return false
    }

    /// Returns whether a node sits inside a `#if DEBUG` compilation block.
    public static func isInsideDebugIfConfig(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let parent = current {
            if let clause = parent.as(IfConfigClauseSyntax.self),
               let condition = clause.condition?.trimmedDescription
            {
                if condition == "DEBUG" || condition.contains("DEBUG") && !condition.hasPrefix("!") {
                    return true
                }
            }
            current = parent.parent
        }
        return false
    }

    /// Returns whether a call expression has a chained modifier call (e.g. `.accessibilityLabel(...)`)
    /// anywhere up its immediate member-access chain.
    public static func hasChainedModifier(named names: Set<String>, on node: some SyntaxProtocol) -> Bool {
        var current: Syntax = Syntax(node)
        while let parent = current.parent {
            if let member = parent.as(MemberAccessExprSyntax.self),
               let base = member.base,
               base.id == current.id
            {
                if names.contains(member.declName.baseName.text) {
                    return true
                }
                if let call = member.parent?.as(FunctionCallExprSyntax.self),
                   call.calledExpression.id == member.id
                {
                    current = Syntax(call)
                    continue
                }
                current = Syntax(member)
                continue
            }
            break
        }
        return false
    }

    /// Returns the chained modifier `FunctionCallExprSyntax` if one matches `name`.
    public static func chainedModifierCall(named name: String, on node: some SyntaxProtocol) -> FunctionCallExprSyntax? {
        var current: Syntax = Syntax(node)
        while let parent = current.parent {
            if let member = parent.as(MemberAccessExprSyntax.self),
               let base = member.base,
               base.id == current.id
            {
                if let call = member.parent?.as(FunctionCallExprSyntax.self),
                   call.calledExpression.id == member.id
                {
                    if member.declName.baseName.text == name {
                        return call
                    }
                    current = Syntax(call)
                    continue
                }
                current = Syntax(member)
                continue
            }
            break
        }
        return nil
    }

    /// Unwraps the outermost expression inside a SwiftUI modifier chain, e.g. for `Image("x").resizable().frame(...)`,
    /// given the `.onTapGesture` call, returns the root base call (`Image("x")`).
    public static func rootExpressionInChain(of expr: ExprSyntax) -> ExprSyntax {
        var current = expr
        while true {
            if let call = current.as(FunctionCallExprSyntax.self),
               let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               let base = member.base
            {
                current = base
            } else if let member = current.as(MemberAccessExprSyntax.self),
                      let base = member.base
            {
                current = base
            } else {
                return current
            }
        }
    }

    /// Checks whether a variable declaration is a `var body: some View` (or `var body: ...`).
    public static func isViewBodyProperty(_ decl: VariableDeclSyntax) -> Bool {
        guard decl.bindingSpecifier.tokenKind == .keyword(.var) else { return false }
        for binding in decl.bindings {
            guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                  pattern.identifier.text == "body",
                  binding.accessorBlock != nil
            else { continue }
            if let typeAnn = binding.typeAnnotation?.type.trimmedDescription {
                if typeAnn.contains("View") { return true }
            }
        }
        return false
    }

    /// Returns true if a variable declaration has a computed getter (accessor block with no willSet/didSet only).
    public static func isComputedProperty(_ decl: VariableDeclSyntax) -> Bool {
        for binding in decl.bindings {
            guard let block = binding.accessorBlock else { continue }
            switch block.accessors {
            case .getter:
                return true
            case let .accessors(list):
                let hasGet = list.contains { $0.accessorSpecifier.tokenKind == .keyword(.get) }
                if hasGet { return true }
            }
        }
        return false
    }

    /// Returns all trailing closure + closure argument bodies of a function call.
    public static func closures(of call: FunctionCallExprSyntax) -> [ClosureExprSyntax] {
        var result = [ClosureExprSyntax]()
        for arg in call.arguments {
            if let closure = arg.expression.as(ClosureExprSyntax.self) {
                result.append(closure)
            }
        }
        if let trailing = call.trailingClosure {
            result.append(trailing)
        }
        for extra in call.additionalTrailingClosures {
            result.append(extra.closure)
        }
        return result
    }

    /// Returns the string literal value if an expression is a simple non-interpolated string literal.
    public static func simpleStringLiteral(_ expr: ExprSyntax) -> String? {
        guard let literal = expr.as(StringLiteralExprSyntax.self) else { return nil }
        var out = ""
        for segment in literal.segments {
            guard case let .stringSegment(seg) = segment else { return nil }
            out += seg.content.text
        }
        return out
    }
}
