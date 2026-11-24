import Foundation
import SwiftSyntax

// MARK: - 38. accessibility/icon-button-missing-label

public struct IconButtonMissingLabelRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "accessibility/icon-button-missing-label",
        title: "Icon-only Button missing accessibilityLabel",
        category: .accessibility,
        defaultSeverity: .error,
        tags: ["voiceover"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["add-accessibility-label"],
        recommendation: "Use `Label(\"Title\", systemImage: ...)` or attach `.accessibilityLabel(...)` to icon-only Buttons.",
        explanation: "A SwiftUI Button whose label contains only an Image gives VoiceOver users an unlabelled or raw SF Symbol name instead of a meaningful action description."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["Button"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        guard file.content.contains("Image(") else { return [] }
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
            guard ASTHelpers.calleeName(node) == "Button", !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            // String-title initializers like `Button("Save") { ... }` already have a text label.
            if let first = node.arguments.first, first.label == nil, first.expression.is(StringLiteralExprSyntax.self) {
                return .visitChildren
            }
            if ASTHelpers.hasChainedModifier(named: ["accessibilityLabel"], on: node) {
                return .visitChildren
            }

            // Locate the label closure:
            // - `Button { action } label: { ... }` -> additionalTrailingClosures named "label"
            // - `Button(action: ...) { label }` -> trailingClosure when action is passed as argument
            let labelClosure: ClosureExprSyntax?
            if let extra = node.additionalTrailingClosures.first(where: { $0.label.text == "label" }) {
                labelClosure = extra.closure
            } else if node.arguments.contains(where: { $0.label?.text == "action" }),
                      let trailing = node.trailingClosure
            {
                labelClosure = trailing
            } else if let labelArg = node.arguments.first(where: { $0.label?.text == "label" }),
                      let closure = labelArg.expression.as(ClosureExprSyntax.self)
            {
                labelClosure = closure
            } else {
                labelClosure = nil
            }

            guard let labelClosure else { return .visitChildren }
            let text = labelClosure.statements.trimmedDescription
            let hasImage = text.contains("Image(")
            let hasTextOrLabel = text.contains("Text(") || text.contains("Label(") || text.contains(".accessibilityLabel(")

            if hasImage && !hasTextOrLabel {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "Icon-only `Button` renders an `Image` with no `Text`, `Label`, or `.accessibilityLabel(...)`.",
                    fixSummary: "Use `Label(\"Action\", systemImage: ...)` or add `.accessibilityLabel(\"...\")`.",
                    fixSteps: [
                        "Add `.accessibilityLabel(\"Descriptive action\")` to the `Button`, or replace the image with `Label(\"Descriptive action\", systemImage: ...)`.",
                    ]
                ))
            }
            return .visitChildren
        }
    }
}

// MARK: - 39. accessibility/image-missing-accessibility

public struct ImageMissingAccessibilityRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "accessibility/image-missing-accessibility",
        title: "Image missing accessibilityLabel or decorative marking",
        category: .accessibility,
        defaultSeverity: .warn,
        tags: ["voiceover"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["add-accessibility-label"],
        recommendation: "Add `.accessibilityLabel(...)` for meaningful images or `.accessibilityHidden(true)` / `Image(decorative:)` for decorative images.",
        explanation: "Unlabelled SwiftUI Images read raw asset or SF Symbol filenames aloud in VoiceOver unless given a label, marked decorative, or enclosed in a labelled control."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["Image("] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var enclosingControlDepth = 0
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = ASTHelpers.calleeName(node)
            if name == "Button" || name == "Label" || name == "NavigationLink" {
                enclosingControlDepth += 1
                return .visitChildren
            }
            guard name == "Image",
                  enclosingControlDepth == 0,
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }

            // `Image(decorative: ...)` is explicitly decorative.
            if node.arguments.contains(where: { $0.label?.text == "decorative" }) {
                return .visitChildren
            }
            // `Image(..., label: Text(...))` has an explicit accessibility label.
            if node.arguments.contains(where: { $0.label?.text == "label" }) {
                return .visitChildren
            }
            if ASTHelpers.hasChainedModifier(named: ["accessibilityLabel", "accessibilityHidden", "accessibilityElement"], on: node) {
                return .visitChildren
            }
            // If an enclosing container carries `.accessibilityElement(children: .combine)` or `.accessibilityHidden(true)`, skip.
            if hasAccessibleEnclosingContainer(node) {
                return .visitChildren
            }

            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`Image` has neither `.accessibilityLabel(...)` nor `.accessibilityHidden(true)` / `Image(decorative:)`.",
                fixSummary: "Add `.accessibilityLabel(\"...\")` if meaningful, or `.accessibilityHidden(true)` / `Image(decorative:)` if decorative.",
                fixSteps: [
                    "For informative images, attach `.accessibilityLabel(\"...\")`.",
                    "For decorative icons/artwork, attach `.accessibilityHidden(true)` or use `Image(decorative: ...)`.",
                ]
            ))
            return .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let name = ASTHelpers.calleeName(node)
            if name == "Button" || name == "Label" || name == "NavigationLink" {
                enclosingControlDepth = max(0, enclosingControlDepth - 1)
            }
        }

        private func hasAccessibleEnclosingContainer(_ node: some SyntaxProtocol) -> Bool {
            var current = node.parent
            while let parent = current {
                if let call = parent.as(FunctionCallExprSyntax.self) {
                    if ASTHelpers.hasChainedModifier(named: ["accessibilityElement", "accessibilityHidden", "accessibilityLabel"], on: call) {
                        return true
                    }
                }
                current = parent.parent
            }
            return false
        }
    }
}

// MARK: - 40. accessibility/tap-gesture-instead-of-button

public struct TapGestureInsteadOfButtonRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "accessibility/tap-gesture-instead-of-button",
        title: ".onTapGesture used on non-interactive view instead of Button",
        category: .accessibility,
        defaultSeverity: .warn,
        tags: ["voiceover"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["use-button"],
        recommendation: "Wrap tappable Text, Image, or Stack views in a Button (or attach `.accessibilityAddTraits(.isButton)`).",
        explanation: "Attaching `.onTapGesture` to Text, Image, VStack, HStack, or ZStack drops the button accessibility trait, Switch Control support, and keyboard focus navigation."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["onTapGesture"] }

    private static let nonInteractiveViews: Set<String> = [
        "Text", "Image", "VStack", "HStack", "ZStack",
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
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "onTapGesture",
                  let base = member.base,
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            // Ignore multi-tap gestures (`count: 2`) which cannot be replaced by a standard Button.
            if let countArg = node.arguments.first(where: { $0.label?.text == "count" }),
               let countVal = Int(countArg.expression.trimmedDescription),
               countVal > 1
            {
                return .visitChildren
            }

            let root = ASTHelpers.rootExpressionInChain(of: base)
            guard let rootCall = root.as(FunctionCallExprSyntax.self) else {
                return .visitChildren
            }
            let viewName = ASTHelpers.calleeName(rootCall)
            guard TapGestureInsteadOfButtonRule.nonInteractiveViews.contains(viewName) else {
                return .visitChildren
            }

            // Check if `.accessibilityAddTraits(.isButton)` is present anywhere on the chain.
            if hasButtonTraitOnChain(from: rootCall) {
                return .visitChildren
            }

            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`.onTapGesture` attached to `\(viewName)` without `.accessibilityAddTraits(.isButton)` omits button semantics for VoiceOver, Switch Control, and keyboard users.",
                fixSummary: "Wrap the `\(viewName)` in a `Button` (with `.buttonStyle(.plain)` if needed).",
                fixSteps: [
                    "Replace `.onTapGesture { ... }` with `Button(action: { ... }) { \(viewName)(...) }`.",
                    "If a gesture recognizer is genuinely required, add `.accessibilityAddTraits(.isButton)`.",
                ]
            ))
            return .visitChildren
        }

        private func hasButtonTraitOnChain(from root: FunctionCallExprSyntax) -> Bool {
            var current: Syntax = Syntax(root)
            while let parent = current.parent {
                if let member = parent.as(MemberAccessExprSyntax.self),
                   let base = member.base,
                   base.id == current.id
                {
                    if let call = member.parent?.as(FunctionCallExprSyntax.self),
                       call.calledExpression.id == member.id
                    {
                        let name = member.declName.baseName.text
                        if name == "accessibilityAddTraits" && call.trimmedDescription.contains("isButton") {
                            return true
                        }
                        if name == "accessibilityAction" {
                            return true
                        }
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
    }
}

// MARK: - 41. accessibility/fixed-font-size

public struct FixedFontSizeRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "accessibility/fixed-font-size",
        title: "Fixed font size breaks Dynamic Type scaling",
        category: .accessibility,
        defaultSeverity: .warn,
        tags: ["dynamic-type"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["use-dynamic-type-font"],
        recommendation: "Use semantic text styles (`.body`, `.headline`), `Font.custom(..., size:, relativeTo:)`, or `@ScaledMetric` instead of fixed point sizes.",
        explanation: "Hardcoding `Font.system(size:)` or `Font.custom(..., fixedSize:)` prevents text from scaling when users enable Larger Text (up to 200% Dynamic Type)."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["system(size:", "fixedSize:"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        var scaledMetricsStack = [Set<String>]()
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            var metrics = Set<String>()
            for member in node.memberBlock.members {
                if let varDecl = member.decl.as(VariableDeclSyntax.self),
                   ASTHelpers.hasAttribute("ScaledMetric", in: varDecl.attributes)
                {
                    for binding in varDecl.bindings {
                        if let ident = binding.pattern.as(IdentifierPatternSyntax.self) {
                            metrics.insert(ident.identifier.text)
                        }
                    }
                }
            }
            scaledMetricsStack.append(metrics)
            return .visitChildren
        }

        override func visitPost(_ node: StructDeclSyntax) {
            _ = scaledMetricsStack.popLast()
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard !ASTHelpers.isInsidePreview(node) else { return .visitChildren }
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self) else {
                return .visitChildren
            }
            let baseText = member.base?.trimmedDescription ?? ""
            let method = member.declName.baseName.text

            // Match `Font.system(size: ...)` or `.system(size: ...)` inside `.font(...)`.
            let isFontContext = baseText == "Font" || baseText == "SwiftUI.Font" || (baseText.isEmpty && isInsideFontModifier(node))
            guard isFontContext else { return .visitChildren }

            if method == "custom",
               node.arguments.contains(where: { $0.label?.text == "fixedSize" })
            {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`Font.custom(..., fixedSize:)` opts out of Dynamic Type text scaling.",
                    fixSummary: "Replace `fixedSize:` with `size: ..., relativeTo: .body` (or another semantic `Font.TextStyle`).",
                    fixSteps: ["Use `Font.custom(\"Name\", size: 16, relativeTo: .body)` so the font scales with Dynamic Type."]
                ))
            } else if method == "system",
                      let sizeArg = node.arguments.first(where: { $0.label?.text == "size" })
            {
                // If size references a `@ScaledMetric` property, it already scales with Dynamic Type!
                let argText = sizeArg.expression.trimmedDescription
                let activeMetrics = scaledMetricsStack.reduce(into: Set<String>()) { $0.formUnion($1) }
                if activeMetrics.contains(where: { argText == $0 || argText.contains($0) }) {
                    return .visitChildren
                }
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`Font.system(size: \(argText))` uses a fixed point size that does not scale with Dynamic Type.",
                    fixSummary: "Use a semantic text style (e.g. `.font(.body)`) or scale the size with `@ScaledMetric`.",
                    fixSteps: [
                        "Prefer semantic styles like `.font(.body)` or `.font(.headline)`.",
                        "When a custom size is required, declare `@ScaledMetric private var fontSize: CGFloat = \(argText)` and pass `size: fontSize`.",
                    ]
                ))
            }
            return .visitChildren
        }

        private func isInsideFontModifier(_ node: FunctionCallExprSyntax) -> Bool {
            var current = node.parent
            for _ in 0..<4 {
                guard let parent = current else { break }
                if let call = parent.as(FunctionCallExprSyntax.self),
                   ASTHelpers.calleeName(call) == "font"
                {
                    return true
                }
                current = parent.parent
            }
            return false
        }
    }
}

// MARK: - 42. accessibility/hidden-interactive-control

public struct HiddenInteractiveControlRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "accessibility/hidden-interactive-control",
        title: ".accessibilityHidden(true) hides interactive control from assistive tech",
        category: .accessibility,
        defaultSeverity: .error,
        tags: ["voiceover"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["remove-accessibility-hidden"],
        recommendation: "Remove `.accessibilityHidden(true)` from interactive controls and hide only decorative subviews.",
        explanation: "Applying `.accessibilityHidden(true)` to a Button, Toggle, TextField, Slider, Picker, NavigationLink, or a container holding one makes the control completely unreachable to VoiceOver and Switch Control users."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["accessibilityHidden"] }

    private static let interactiveControls: Set<String> = [
        "Button", "Toggle", "TextField", "SecureField", "Slider",
        "Picker", "Stepper", "NavigationLink", "Link", "DatePicker", "ColorPicker", "Menu",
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
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "accessibilityHidden",
                  let firstArg = node.arguments.first,
                  firstArg.expression.trimmedDescription == "true",
                  let base = member.base,
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }

            let root = ASTHelpers.rootExpressionInChain(of: base)
            if let controlName = findInteractiveControl(in: root) {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`.accessibilityHidden(true)` hides interactive `\(controlName)` from VoiceOver and Switch Control.",
                    fixSummary: "Remove `.accessibilityHidden(true)` from the `\(controlName)` or container and apply it only to decorative subviews.",
                    fixSteps: [
                        "Remove `.accessibilityHidden(true)` from `\(controlName)` (or its enclosing stack) so assistive technology can reach it.",
                    ]
                ))
            }
            return .visitChildren
        }

        private func findInteractiveControl(in expr: ExprSyntax) -> String? {
            if let call = expr.as(FunctionCallExprSyntax.self) {
                let name = ASTHelpers.calleeName(call)
                if HiddenInteractiveControlRule.interactiveControls.contains(name) {
                    return name
                }
                let finder = ControlFinder()
                finder.walk(call)
                return finder.foundControl
            }
            return nil
        }
    }

    private final class ControlFinder: SyntaxVisitor {
        var foundControl: String?
        init() { super.init(viewMode: .sourceAccurate) }
        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = ASTHelpers.calleeName(node)
            if HiddenInteractiveControlRule.interactiveControls.contains(name) {
                foundControl = name
                return .skipChildren
            }
            return .visitChildren
        }
    }
}

// MARK: - 43. accessibility/unreduced-repeating-motion

public struct UnreducedRepeatingMotionRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "accessibility/unreduced-repeating-motion",
        title: "Repeating animation ignores accessibilityReduceMotion",
        category: .accessibility,
        defaultSeverity: .warn,
        tags: ["motion"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["gate-reduce-motion"],
        recommendation: "Read `@Environment(\\.accessibilityReduceMotion)` and disable or simplify `.repeatForever(...)` animations when Reduce Motion is enabled.",
        explanation: "Continuous `.repeatForever` animations can cause motion sickness and discomfort for users who have enabled Reduce Motion in system accessibility settings."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["repeatForever"] }

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        // Fast check: if file already checks accessibilityReduceMotion or isReduceMotionEnabled, skip.
        if file.content.contains("accessibilityReduceMotion") || file.content.contains("isReduceMotionEnabled") {
            return []
        }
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
            guard ASTHelpers.calleeName(node) == "repeatForever", !ASTHelpers.isInsidePreview(node) else {
                return .visitChildren
            }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`.repeatForever(...)` animation runs without checking `@Environment(\\.accessibilityReduceMotion)`.",
                fixSummary: "Add `@Environment(\\.accessibilityReduceMotion) private var reduceMotion` and skip repeating motion when true.",
                fixSteps: [
                    "Declare `@Environment(\\.accessibilityReduceMotion) private var reduceMotion` on the view.",
                    "Pass `reduceMotion ? nil : .default.repeatForever(...)` to `.animation(...)` / `withAnimation`.",
                ]
            ))
            return .visitChildren
        }
    }
}
