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
            if text.contains(".accessibilityLabel(") {
                return .visitChildren
            }
            let summary = Self.inspectLabelViews(in: labelClosure.statements)
            if summary.hasImage && !summary.hasNonImageContent {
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

        private static let pureLayoutOrShapeViews: Set<String> = [
            "HStack", "VStack", "ZStack", "Group", "Spacer", "Divider",
            "Color", "Rectangle", "Circle", "Ellipse", "Capsule", "RoundedRectangle",
            "EmptyView", "AnyView",
        ]

        private static func inspectLabelViews(in statements: CodeBlockItemListSyntax) -> (hasImage: Bool, hasNonImageContent: Bool) {
            var hasImage = false
            var hasNonImage = false
            for item in statements {
                if let ifExpr = item.item.as(IfExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) {
                    let bodyRes = inspectLabelViews(in: ifExpr.body.statements)
                    hasImage = hasImage || bodyRes.hasImage
                    hasNonImage = hasNonImage || bodyRes.hasNonImageContent
                    if let elseBody = ifExpr.elseBody {
                        switch elseBody {
                        case let .codeBlock(block):
                            let eRes = inspectLabelViews(in: block.statements)
                            hasImage = hasImage || eRes.hasImage
                            hasNonImage = hasNonImage || eRes.hasNonImageContent
                        case let .ifExpr(nestedIf):
                            let eRes = inspectLabelViews(in: nestedIf.body.statements)
                            hasImage = hasImage || eRes.hasImage
                            hasNonImage = hasNonImage || eRes.hasNonImageContent
                        }
                    }
                    continue
                }
                guard let expr = item.item.as(ExprSyntax.self) else { continue }
                let root = ASTHelpers.rootExpressionInChain(of: expr)
                if let call = root.as(FunctionCallExprSyntax.self) {
                    let name = ASTHelpers.calleeName(call)
                    if name == "Image" {
                        hasImage = true
                    } else if pureLayoutOrShapeViews.contains(name) {
                        for nestedClosure in ASTHelpers.closures(of: call) {
                            let nested = inspectLabelViews(in: nestedClosure.statements)
                            hasImage = hasImage || nested.hasImage
                            hasNonImage = hasNonImage || nested.hasNonImageContent
                        }
                    } else {
                        // Text, Label, custom subview, helper function, etc.
                        hasNonImage = true
                    }
                } else {
                    // Non-call view expression such as a helper property (`titleLabel`, `self.titleView`).
                    hasNonImage = true
                }
            }
            return (hasImage, hasNonImage)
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
            // Skip `Image(...)` passed as a function/initializer argument (the callee component owns accessibility).
            if isPassedAsCallArgument(node) {
                return .visitChildren
            }
            // Skip decorative `Image(systemName:)` adjacent to `Text(...)` / `Label(...)` in the same stack container.
            if node.arguments.contains(where: { $0.label?.text == "systemName" }),
               isAdjacentToTextInSameContainer(node)
            {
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

        private func isPassedAsCallArgument(_ node: FunctionCallExprSyntax) -> Bool {
            // Walk up any modifier chain attached to `Image(...)` (e.g. `Row(icon: Image(...).resizable())`).
            var current: Syntax = Syntax(node)
            while let parent = current.parent {
                if let member = parent.as(MemberAccessExprSyntax.self),
                   let base = member.base,
                   base.id == current.id
                {
                    if let call = member.parent?.as(FunctionCallExprSyntax.self),
                       call.calledExpression.id == member.id
                    {
                        current = Syntax(call)
                        continue
                    }
                    current = Syntax(member)
                    continue
                }
                if let arg = parent.as(LabeledExprSyntax.self),
                   let argList = arg.parent?.as(LabeledExprListSyntax.self),
                   let outerCall = argList.parent?.as(FunctionCallExprSyntax.self)
                {
                    let outerName = ASTHelpers.calleeName(outerCall)
                    // Exclude thin wrapper calls like `AnyView(Image(...))`.
                    return outerName != "AnyView"
                }
                break
            }
            return false
        }

        private func isAdjacentToTextInSameContainer(_ node: FunctionCallExprSyntax) -> Bool {
            // Walk up to the enclosing `CodeBlockItemListSyntax` of the container closure (HStack/VStack/ZStack).
            var current: Syntax? = Syntax(node)
            while let parent = current?.parent {
                if let itemList = parent.as(CodeBlockItemListSyntax.self) {
                    if let closure = itemList.parent?.as(ClosureExprSyntax.self),
                       let containerCall = closure.parent?.as(FunctionCallExprSyntax.self)
                        ?? closure.parent?.as(LabeledExprSyntax.self)?.parent?.parent?.as(FunctionCallExprSyntax.self)
                    {
                        let containerName = ASTHelpers.calleeName(containerCall)
                        if containerName == "HStack" || containerName == "VStack" || containerName == "ZStack" {
                            let hasSiblingText = itemList.contains { item in
                                let desc = item.trimmedDescription
                                return desc.contains("Text(") || desc.contains("Label(")
                            }
                            if hasSiblingText { return true }
                        }
                    }
                    return false
                }
                current = parent
            }
            return false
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
            let fontModifier = enclosingFontModifier(node)
            let isFontContext = baseText == "Font" || baseText == "SwiftUI.Font" || (baseText.isEmpty && fontModifier != nil)
            guard isFontContext else { return .visitChildren }

            // Do not flag fixed font sizes applied to SF Symbol Images, `.labelStyle(.iconOnly)` views,
            // or `.accessibilityHidden(true)` decorative views.
            if let fontModifier, isAppliedToIconOrHiddenView(fontModifier) {
                return .visitChildren
            }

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

        private func enclosingFontModifier(_ node: FunctionCallExprSyntax) -> FunctionCallExprSyntax? {
            var current = node.parent
            for _ in 0..<4 {
                guard let parent = current else { break }
                if let call = parent.as(FunctionCallExprSyntax.self),
                   ASTHelpers.calleeName(call) == "font"
                {
                    return call
                }
                current = parent.parent
            }
            return nil
        }

        private func isAppliedToIconOrHiddenView(_ fontModifier: FunctionCallExprSyntax) -> Bool {
            guard let member = fontModifier.calledExpression.as(MemberAccessExprSyntax.self),
                  let base = member.base
            else {
                return false
            }
            let root = ASTHelpers.rootExpressionInChain(of: base)
            if let rootCall = root.as(FunctionCallExprSyntax.self) {
                let rootName = ASTHelpers.calleeName(rootCall)
                // SF Symbol / Image views commonly size glyphs via `.font(.system(size:))`.
                if rootName == "Image" {
                    return true
                }
                // Check the full modifier chain starting from `rootCall` for `.labelStyle(.iconOnly)` or `.accessibilityHidden(true)`.
                var current: Syntax = Syntax(rootCall)
                while let parent = current.parent {
                    if let parentMember = parent.as(MemberAccessExprSyntax.self),
                       let parentBase = parentMember.base,
                       parentBase.id == current.id
                    {
                        if let call = parentMember.parent?.as(FunctionCallExprSyntax.self),
                           call.calledExpression.id == parentMember.id
                        {
                            let modName = parentMember.declName.baseName.text
                            if modName == "labelStyle", call.trimmedDescription.contains("iconOnly") {
                                return true
                            }
                            if modName == "accessibilityHidden",
                               call.arguments.first?.expression.trimmedDescription == "true"
                            {
                                return true
                            }
                            current = Syntax(call)
                            continue
                        }
                        current = Syntax(parentMember)
                        continue
                    }
                    break
                }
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
        explanation: "Applying `.accessibilityHidden(true)` to a Button, Toggle, TextField, Slider, Picker, NavigationLink, tappable view, or a container holding one makes the control completely unreachable to VoiceOver and Switch Control users. Intentional modal/sheet dismiss backdrop scrims (`Color`, `Rectangle`, or material fills with `.ignoresSafeArea()` or translucent scrim styling) are exempt."
    )

    public init() {}

    public var requiredImports: Set<String> { ["SwiftUI"] }
    public var requiredSubstrings: [String] { ["accessibilityHidden"] }

    private static let interactiveControls: Set<String> = [
        "Button", "Toggle", "TextField", "SecureField", "Slider",
        "Picker", "Stepper", "NavigationLink", "Link", "DatePicker", "ColorPicker", "Menu",
    ]

    private static let scrimRootTypes: Set<String> = [
        "Color", "Rectangle", "RoundedRectangle", "VisualEffectView",
    ]

    private static let scrimKeywords: [String] = [
        "scrim", "backdrop", "dimmer", "material", "blur",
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
            } else if hasTapGestureOnChain(from: root), !isModalDismissScrim(root: root, hiddenNode: node) {
                let targetName = describeRootView(root)
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`.accessibilityHidden(true)` hides tappable `\(targetName)` (`.onTapGesture`) from VoiceOver and Switch Control.",
                    fixSummary: "Remove `.accessibilityHidden(true)` from the tappable view or replace it with an accessible `Button`.",
                    fixSteps: [
                        "Remove `.accessibilityHidden(true)` so assistive technology can activate the tap action.",
                    ]
                ))
            }
            return .visitChildren
        }

        private func hasTapGestureOnChain(from root: ExprSyntax) -> Bool {
            ASTHelpers.hasChainedModifier(named: ["onTapGesture"], on: root)
        }

        private func describeRootView(_ root: ExprSyntax) -> String {
            if let call = root.as(FunctionCallExprSyntax.self) {
                return ASTHelpers.calleeName(call)
            }
            return root.trimmedDescription
        }

        private func isModalDismissScrim(root: ExprSyntax, hiddenNode: FunctionCallExprSyntax) -> Bool {
            let rootText = root.trimmedDescription
            let lowerRoot = rootText.lowercased()
            let rootName: String
            if let call = root.as(FunctionCallExprSyntax.self) {
                rootName = ASTHelpers.calleeName(call)
            } else if let member = root.as(MemberAccessExprSyntax.self) {
                rootName = member.base?.trimmedDescription ?? member.declName.baseName.text
            } else {
                rootName = rootText
            }

            let isNonSemanticShapeOrFill = HiddenInteractiveControlRule.scrimRootTypes.contains(rootName)
                || rootText.hasPrefix("Color.")
                || lowerRoot.contains("material")
                || HiddenInteractiveControlRule.scrimKeywords.contains(where: { lowerRoot.contains($0) })
            guard isNonSemanticShapeOrFill else {
                return false
            }

            // Walk the full modifier chain starting from `root` to check for `.ignoresSafeArea()` or scrim/backdrop styling.
            let fullChainText = fullModifierChainDescription(from: root, fallback: hiddenNode).lowercased()
            if fullChainText.contains("ignoressafearea") || fullChainText.contains("edgesignoringsafearea") {
                return true
            }
            if fullChainText.contains(".opacity(")
                || fullChainText.contains(".fill(")
                || fullChainText.contains(".background(")
                || HiddenInteractiveControlRule.scrimKeywords.contains(where: { fullChainText.contains($0) })
            {
                return true
            }
            return false
        }

        private func fullModifierChainDescription(from root: ExprSyntax, fallback: FunctionCallExprSyntax) -> String {
            var current: Syntax = Syntax(root)
            while let parent = current.parent {
                if let member = parent.as(MemberAccessExprSyntax.self),
                   let base = member.base,
                   base.id == current.id
                {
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
            return current.trimmedDescription.isEmpty ? fallback.trimmedDescription : current.trimmedDescription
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
