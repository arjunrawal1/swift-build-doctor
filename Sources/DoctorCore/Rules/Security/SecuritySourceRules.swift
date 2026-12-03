import Foundation
import SwiftSyntax

// MARK: - 30. security/hardcoded-secret

public struct HardcodedSecretRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "security/hardcoded-secret",
        title: "Hardcoded secret, API key, or private key in source or config",
        category: .security,
        defaultSeverity: .error,
        tags: ["secrets"],
        needs: [.sourceAST, .plist],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["remove-hardcoded-secret"],
        recommendation: "Rotate the exposed credential immediately and inject secrets at runtime or via secure build configuration.",
        explanation: "Embedding API keys, cloud credentials, JWTs, or private keys in source code, plists, or xcconfig files exposes them in git history and compiled app bundles. Well-known public/publishable client-side mobile SDK keys (e.g. Stripe `pk_live_`/`pk_test_`, RevenueCat `appl_`/`goog_`/`amzn_`, Intercom `ios_sdk-`, Statsig `client-`, PostHog `phc_`) are exempt."
    )

    public init() {}

    private static let highConfidencePatterns: [(label: String, regex: String)] = [
        ("AWS access key ID", #"AKIA[0-9A-Z]{16}"#),
        ("Stripe live key", #"(?:sk|rk)_live_[0-9A-Za-z]{16,}"#),
        ("GitHub personal access token", #"(?:ghp|gho|ghu|ghs)_[0-9A-Za-z]{30,}|github_pat_[0-9A-Za-z_]{30,}"#),
        ("Google API key", #"AIza[0-9A-Za-z_-]{35}"#),
        ("Slack token", #"xox[baprs]-[0-9A-Za-z-]{10,}"#),
        ("PEM private key", #"-----BEGIN (?:RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----"#),
        ("JSON Web Token", #"eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"#),
    ]

    /// Public / publishable client-side mobile SDK keys that are intentionally shipped in app bundles.
    private static let publicClientSDKKeyPatterns: [String] = [
        #"^(?:appl|goog|amzn)_[A-Za-z0-9]{10,}$"#,
        #"^ios_sdk-[A-Za-z0-9_-]{8,}$"#,
        #"^client-[A-Za-z0-9_-]{16,}$"#,
        #"^pk_(?:live|test)_[0-9A-Za-z]{16,}$"#,
        #"^phc_[A-Za-z0-9_-]{16,}$"#,
    ]

    private static let sensitiveNameFragments = [
        "apikey", "api_key", "secret", "clientsecret", "client_secret",
        "privatekey", "private_key", "password", "passwd", "accesstoken",
        "access_token", "authtoken", "auth_token", "bearertoken", "signingkey",
    ]

    private static let placeholderTokens = [
        "example", "placeholder", "your_", "your-", "changeme", "dummy",
        "sample", "fake", "mock", "test_", "test-", "xxxx", "****", "redacted",
        "todo", "replace_me", "_secret_x", "secret_x", "<", ">", "$(", "${",
    ]

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        // Quick skip if file has no string literals at all.
        guard file.content.contains("\"") else { return [] }
        let fileName = URL(fileURLWithPath: file.displayPath).lastPathComponent.lowercased()
        let isTemplateFile = fileName.hasSuffix("templates.swift") || fileName.hasSuffix("template.swift")
        let visitor = Visitor(file: file, metadata: metadata, isTemplateFile: isTemplateFile)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    public func run(context: RuleContext) -> RuleOutput {
        var findings = context.sourceAnalysis?.findingsByRule[metadata.id] ?? []
        if context.sourceAnalysis == nil {
            let analysis = SourceAnalyzer.analyze(
                model: context.model,
                summary: context.summary,
                rules: [self],
                config: context.config,
                options: SourceAnalyzer.Options(noCache: true, noParallel: true)
            )
            findings = analysis.findingsByRule[metadata.id] ?? []
        }

        // Also scan first-party Info.plist and .xcconfig files referenced by the project.
        var scannedPaths = Set<String>()
        for moduleID in context.summary.scope.modules {
            guard let module = context.model.modules[moduleID],
                  module.origin.isFirstParty,
                  module.kind != .tests
            else { continue }
            if let plist = module.infoPlistPath, scannedPaths.insert(plist).inserted {
                findings.append(contentsOf: scanConfigFile(at: plist, root: context.model.root, target: module.name))
            }
            for res in module.resources {
                let lower = res.lowercased()
                if (lower.hasSuffix(".plist") || lower.hasSuffix(".xcconfig")), scannedPaths.insert(res).inserted {
                    findings.append(contentsOf: scanConfigFile(at: res, root: context.model.root, target: module.name))
                }
            }
        }
        return RuleOutput(findings: findings)
    }

    private func scanConfigFile(at path: String, root: String, target: String) -> [Finding] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let display = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
        let lines = text.components(separatedBy: "\n")
        var findings = [Finding]()
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("//"), !trimmed.hasPrefix("#") else { continue }
            if let label = Self.matchHighConfidenceSecret(in: trimmed) {
                let lineNum = idx + 1
                let fp = String(SHA256.hexDigest(of: "\(metadata.id)\n\(display)\n\(label)\n\(lineNum)").prefix(16))
                findings.append(Finding(
                    id: "\(display)::\(lineNum):1::\(metadata.id)::\(fp.prefix(8))",
                    fingerprint: fp,
                    rule: metadata.id,
                    severity: .error,
                    category: .security,
                    tags: metadata.tags,
                    scopeKind: .fileLevel,
                    fileContext: .production,
                    filePath: display,
                    line: lineNum,
                    column: 1,
                    endLine: lineNum,
                    target: target,
                    title: metadata.title,
                    message: "Detected hardcoded \(label) in `\(display)` (value redacted).",
                    help: metadata.recommendation,
                    confidence: .high,
                    fix: FindingFix(
                        kind: "remove-hardcoded-secret",
                        summary: "Rotate the exposed credential and remove it from `\(display)`.",
                        steps: [
                            "Revoke and rotate the exposed credential.",
                            "Inject secrets via CI environment variables or fetch short-lived tokens from your backend.",
                        ]
                    ),
                    locations: ["\(display):\(lineNum)"]
                ))
            }
        }
        return findings
    }

    static func isPublicClientSDKKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return publicClientSDKKeyPatterns.contains { pattern in
            trimmed.range(of: pattern, options: .regularExpression) != nil
        }
    }

    static func matchHighConfidenceSecret(in value: String) -> String? {
        if isPublicClientSDKKey(value) {
            return nil
        }
        let lower = value.lowercased()
        if placeholderTokens.contains(where: { lower.contains($0) }) {
            return nil
        }
        for (label, pattern) in highConfidencePatterns {
            if value.range(of: pattern, options: .regularExpression) != nil {
                return label
            }
        }
        return nil
    }

    static func isLikelyHardcodedSecretValue(_ value: String, variableName: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 16, trimmed.count <= 512 else { return false }
        if isPublicClientSDKKey(trimmed) {
            return false
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("/") || trimmed.contains(" ") {
            return false
        }
        if placeholderTokens.contains(where: { lower.contains($0) }) {
            return false
        }
        // Exclude reverse-DNS / bundle-style Keychain & UserDefaults key identifiers (e.g. "org.example.app.password").
        if isReverseDNSIdentifier(trimmed) {
            return false
        }
        // Exclude pure lowercase snake_case or kebab-case identifier keys (e.g. "notifications_private_key").
        if isIdentifierKeyName(trimmed) {
            return false
        }
        let lowerName = variableName.lowercased()
        guard sensitiveNameFragments.contains(where: { lowerName.contains($0) }) else {
            return false
        }
        // Ignore obvious non-secret UI labels or identifier keys (e.g. `passwordKey = "com.app.password"`).
        if lowerName.hasSuffix("keyname") || lowerName.hasSuffix("identifier") || lowerName.hasSuffix("header") || lowerName.hasSuffix("title") || lowerName.hasSuffix("message") {
            return false
        }
        return shannonEntropy(trimmed) >= 3.2
    }

    private static func isReverseDNSIdentifier(_ value: String) -> Bool {
        // Matches 3+ dot-separated identifier segments like "com.example.AppEnvironment.oauthToken".
        value.range(of: #"^[A-Za-z][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+){2,}$"#, options: .regularExpression) != nil
    }

    private static func isIdentifierKeyName(_ value: String) -> Bool {
        // Pure lowercase snake_case (`notifications_private_key`, `api_access_token`) or kebab-case (`auth-token-key`)
        // without digits mixed like random hex/base64 secrets.
        if value.range(of: #"^[a-z]+(?:_[a-z]+)+$"#, options: .regularExpression) != nil {
            return true
        }
        if value.range(of: #"^[a-z]+(?:-[a-z]+)+$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func shannonEntropy(_ string: String) -> Double {
        guard !string.isEmpty else { return 0 }
        var counts = [Character: Int]()
        for ch in string { counts[ch, default: 0] += 1 }
        let len = Double(string.count)
        var entropy = 0.0
        for count in counts.values {
            let p = Double(count) / len
            entropy -= p * log2(p)
        }
        return entropy
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        let isTemplateFile: Bool
        var reportedLines = Set<Int>()
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata, isTemplateFile: Bool) {
            self.file = file
            self.metadata = metadata
            self.isTemplateFile = isTemplateFile
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
            guard !ASTHelpers.isInsidePreview(node),
                  let literal = ASTHelpers.simpleStringLiteral(ExprSyntax(node)),
                  !literal.isEmpty
            else {
                return .visitChildren
            }
            let loc = file.location(of: node)
            guard !reportedLines.contains(loc.line) else { return .visitChildren }

            if let label = HardcodedSecretRule.matchHighConfidenceSecret(in: literal) {
                reportedLines.insert(loc.line)
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "Detected hardcoded \(label) in string literal (value redacted).",
                    fixSummary: "Rotate the exposed credential and remove it from source control.",
                    fixSteps: [
                        "Immediately revoke and rotate the exposed credential.",
                        "Provide runtime secrets via backend token exchange or secure build injection.",
                    ]
                ))
                return .visitChildren
            }

            // Skip heuristic secret assignment checks inside `*Templates.swift` / `*Template.swift` files.
            guard !isTemplateFile else { return .visitChildren }

            // Check contextual variable / constant / dictionary assignment.
            if let assignedName = enclosingAssignedName(for: node),
               HardcodedSecretRule.isLikelyHardcodedSecretValue(literal, variableName: assignedName)
            {
                reportedLines.insert(loc.line)
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "High-entropy secret literal assigned to `\(assignedName)` (value redacted).",
                    fixSummary: "Rotate the credential and load `\(assignedName)` from secure configuration or Keychain.",
                    fixSteps: [
                        "Rotate the hardcoded secret value.",
                        "Inject secrets outside source control and avoid embedding long-lived private keys in client apps.",
                    ]
                ))
            }
            return .visitChildren
        }

        private func enclosingAssignedName(for node: StringLiteralExprSyntax) -> String? {
            if let initClause = node.parent?.as(InitializerClauseSyntax.self),
               let binding = initClause.parent?.as(PatternBindingSyntax.self)
            {
                return binding.pattern.trimmedDescription
            }
            if let dictElem = node.parent?.as(DictionaryElementSyntax.self),
               dictElem.value.id == node.id,
               let keyStr = ASTHelpers.simpleStringLiteral(dictElem.key)
            {
                return keyStr
            }
            if let labeled = node.parent?.as(LabeledExprSyntax.self), let label = labeled.label?.text {
                return label
            }
            return nil
        }
    }
}

// MARK: - 31. security/sensitive-data-in-userdefaults

public struct SensitiveDataInUserDefaultsRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "security/sensitive-data-in-userdefaults",
        title: "Sensitive credential or token stored in UserDefaults / @AppStorage",
        category: .security,
        defaultSeverity: .error,
        tags: ["storage"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["move-to-keychain"],
        recommendation: "Store tokens, passwords, secrets, and credentials in the Keychain instead of UserDefaults or @AppStorage.",
        explanation: "UserDefaults and @AppStorage persist data in an unencrypted plist file inside the app container that is accessible in backups and on compromised devices."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["UserDefaults", "@AppStorage"] }

    private static let sensitiveKeyWords = [
        "token", "password", "passwd", "secret", "jwt", "session",
        "privatekey", "private_key", "apikey", "api_key", "credential",
        "accesstoken", "authtoken", "refreshtoken",
    ]

    private static let benignPrefixes = ["has", "is", "did", "should", "show", "enable", "disable", "last"]
    private static let benignSuffixes = ["count", "enabled", "dismissed", "shown", "date", "timestamp", "banner", "prompt", "expiry", "expiresat"]

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    static func isSensitiveStorageKey(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        let parts = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if let first = parts.first, benignPrefixes.contains(first) {
            return false
        }
        if let last = parts.last, benignSuffixes.contains(last) {
            return false
        }
        // Also check camelCase prefixes/suffixes on the unsplit string.
        let compact = lower.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ".", with: "")
        for suffix in benignSuffixes where compact.hasSuffix(suffix) {
            return false
        }
        for prefix in ["hasseen", "islogged", "didshow", "shouldshow"] where compact.hasPrefix(prefix) {
            return false
        }
        return sensitiveKeyWords.contains { compact.contains($0.replacingOccurrences(of: "_", with: "")) }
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

        override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
            guard node.attributeName.trimmedDescription == "AppStorage",
                  case let .argumentList(args) = node.arguments,
                  let first = args.first,
                  let key = ASTHelpers.simpleStringLiteral(first.expression),
                  SensitiveDataInUserDefaultsRule.isSensitiveStorageKey(key)
            else {
                return .visitChildren
            }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`@AppStorage(\"\(key)\")` stores sensitive data in unencrypted UserDefaults.",
                fixSummary: "Store `\(key)` in the Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` or `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.",
                fixSteps: [
                    "Remove `@AppStorage(\"\(key)\")` and store the secret in Keychain instead.",
                ]
            ))
            return .visitChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "set",
                  let baseText = member.base?.trimmedDescription,
                  baseText.contains("UserDefaults") || baseText.lowercased().contains("defaults"),
                  let keyArg = node.arguments.first(where: { $0.label?.text == "forKey" }),
                  let key = ASTHelpers.simpleStringLiteral(keyArg.expression),
                  SensitiveDataInUserDefaultsRule.isSensitiveStorageKey(key)
            else {
                return .visitChildren
            }
            // Ignore obvious boolean/integer flag writes like `defaults.set(true, forKey: "sessionActive")`.
            if let valueArg = node.arguments.first {
                if valueArg.expression.is(BooleanLiteralExprSyntax.self)
                    || valueArg.expression.is(IntegerLiteralExprSyntax.self)
                {
                    return .visitChildren
                }
            }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "`UserDefaults.set(..., forKey: \"\(key)\")` writes a sensitive value to an unencrypted plist.",
                fixSummary: "Store `\(key)` in the Keychain instead of `UserDefaults`.",
                fixSteps: [
                    "Replace `UserDefaults` storage for `\(key)` with Keychain (`SecItemAdd` / `SecItemUpdate`).",
                ]
            ))
            return .visitChildren
        }
    }
}

// MARK: - 32. security/weak-keychain-accessibility

public struct WeakKeychainAccessibilityRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "security/weak-keychain-accessibility",
        title: "Deprecated kSecAttrAccessibleAlways Keychain accessibility",
        category: .security,
        defaultSeverity: .error,
        tags: ["storage"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["strengthen-keychain-accessibility"],
        recommendation: "Use kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly or kSecAttrAccessibleWhenUnlockedThisDeviceOnly.",
        explanation: "`kSecAttrAccessibleAlways` and `kSecAttrAccessibleAlwaysThisDeviceOnly` have been deprecated since iOS 12 and allow Keychain items to be read even while the device is locked."
    )

    public init() {}

    public var requiredSubstrings: [String] { ["kSecAttrAccessibleAlways"] }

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

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.baseName.text
            if name == "kSecAttrAccessibleAlways" || name == "kSecAttrAccessibleAlwaysThisDeviceOnly" {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`\(name)` leaves Keychain items accessible even when the device is locked.",
                    fixSummary: "Replace `\(name)` with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` or `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.",
                    fixSteps: [
                        "Use `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` for foreground secrets or `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` for background tasks.",
                    ]
                ))
            }
            return .visitChildren
        }
    }
}

// MARK: - 34. security/insecure-crypto

public struct InsecureCryptoRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "security/insecure-crypto",
        title: "Broken cryptographic hash or cipher (MD5, SHA1, DES, 3DES, ECB)",
        category: .security,
        defaultSeverity: .error,
        tags: ["crypto"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["use-modern-crypto"],
        recommendation: "Use CryptoKit SHA256/SHA512 for hashing and AES.GCM or ChaChaPoly for authenticated encryption.",
        explanation: "MD5, SHA-1, DES, 3DES, and ECB cipher mode are cryptographically broken and violate OWASP MASVS-CRYPTO."
    )

    public init() {}

    public var requiredSubstrings: [String] {
        ["Insecure.MD5", "Insecure.SHA1", "CC_MD5", "CC_SHA1", "kCCAlgorithmDES", "kCCAlgorithm3DES", "kCCOptionECBMode"]
    }

    private static let insecureSymbols: Set<String> = [
        "CC_MD5", "CC_SHA1", "kCCAlgorithmDES", "kCCAlgorithm3DES", "kCCOptionECBMode",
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

        override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
            let full = node.trimmedDescription
            if full == "Insecure.MD5" || full == "Insecure.SHA1"
                || full == "CryptoKit.Insecure.MD5" || full == "CryptoKit.Insecure.SHA1"
            {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`\(full)` uses a cryptographically broken hash algorithm.",
                    fixSummary: "Replace `\(full)` with CryptoKit `SHA256` or `SHA512`.",
                    fixSteps: ["Use `CryptoKit.SHA256.hash(data:)` or `SHA512.hash(data:)` instead of `\(full)`."]
                ))
            }
            return .visitChildren
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            let name = node.baseName.text
            if InsecureCryptoRule.insecureSymbols.contains(name) {
                findings.append(file.makeFinding(
                    metadata: metadata,
                    node: node,
                    message: "`\(name)` uses a broken cryptographic primitive.",
                    fixSummary: "Migrate to CryptoKit `SHA256`/`SHA512` or `AES.GCM`/`ChaChaPoly`.",
                    fixSteps: ["Replace `\(name)` with modern authenticated CryptoKit primitives (`AES.GCM` / `ChaChaPoly` / `SHA256`)."]
                ))
            }
            return .visitChildren
        }
    }
}

// MARK: - 35. security/sql-string-interpolation

public struct SQLStringInterpolationRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "security/sql-string-interpolation",
        title: "String interpolation passed into raw SQL execution API",
        category: .security,
        defaultSeverity: .error,
        tags: ["storage"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .high,
        scored: true,
        fixKinds: ["parameterize-sql"],
        recommendation: "Use parameterized SQL bindings (`?` with arguments) or GRDB `SQL` literal interpolation instead of Swift string interpolation.",
        explanation: "Interpolating runtime values directly into raw SQL strings (`sqlite3_exec`, `sqlite3_prepare_v2`, raw `sql:` String parameters) enables SQL injection."
    )

    public init() {}

    public var requiredSubstrings: [String] {
        ["sqlite3_exec", "sqlite3_prepare", "sql:"]
    }

    private static let sqliteFunctions: Set<String> = [
        "sqlite3_exec", "sqlite3_prepare", "sqlite3_prepare_v2", "sqlite3_prepare_v3",
    ]

    private static let sqlKeywords = [
        "SELECT ", "INSERT ", "UPDATE ", "DELETE ", "DROP ", "ALTER ", "CREATE ", "REPLACE ", "WITH ",
    ]

    public func analyze(file: ParsedSourceFile, config: DoctorConfig) -> [Finding] {
        let visitor = Visitor(file: file, metadata: metadata)
        visitor.walk(file.syntaxTree)
        return visitor.findings
    }

    private final class Visitor: SyntaxVisitor {
        let file: ParsedSourceFile
        let metadata: RuleMetadata
        /// Local variables initialized with an interpolated SQL string literal in the current scope.
        var interpolatedSQLVars = Set<String>()
        var findings = [Finding]()

        init(file: ParsedSourceFile, metadata: RuleMetadata) {
            self.file = file
            self.metadata = metadata
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
            if let ident = node.pattern.as(IdentifierPatternSyntax.self),
               let initExpr = node.initializer?.value,
               isInterpolatedSQLString(initExpr)
            {
                // Skip explicit `: SQL` typed GRDB literals (which are safely parameterized).
                let typeText = node.typeAnnotation?.type.trimmedDescription ?? ""
                if typeText != "SQL" && !typeText.hasSuffix(".SQL") {
                    interpolatedSQLVars.insert(ident.identifier.text)
                }
            }
            return .visitChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let callee = ASTHelpers.calleeName(node)
            if SQLStringInterpolationRule.sqliteFunctions.contains(callee) {
                for arg in node.arguments {
                    if isInterpolatedSQLString(arg.expression) || referencesInterpolatedSQLVar(arg.expression) {
                        report(node, api: callee)
                        return .visitChildren
                    }
                }
            } else if let sqlArg = node.arguments.first(where: { $0.label?.text == "sql" }) {
                if isInterpolatedSQLString(sqlArg.expression) || referencesInterpolatedSQLVar(sqlArg.expression) {
                    report(node, api: "\(callee)(sql:)")
                }
            }
            return .visitChildren
        }

        private func isInterpolatedSQLString(_ expr: ExprSyntax) -> Bool {
            guard let str = expr.as(StringLiteralExprSyntax.self) else { return false }
            let hasInterpolation = str.segments.contains {
                if case .expressionSegment = $0 { return true }
                return false
            }
            guard hasInterpolation else { return false }
            let upper = str.trimmedDescription.uppercased()
            return SQLStringInterpolationRule.sqlKeywords.contains { upper.contains($0) }
        }

        private func referencesInterpolatedSQLVar(_ expr: ExprSyntax) -> Bool {
            if let ref = expr.as(DeclReferenceExprSyntax.self) {
                return interpolatedSQLVars.contains(ref.baseName.text)
            }
            return false
        }

        private func report(_ node: FunctionCallExprSyntax, api: String) {
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "Interpolated SQL string passed to `\(api)` risks SQL injection.",
                fixSummary: "Use parameterized placeholders (`?`) with explicit `arguments:` or GRDB `SQL` literal interpolation.",
                fixSteps: [
                    "Replace `\\(...)` interpolation in the SQL string with `?` placeholders and pass values via bound arguments.",
                ]
            ))
        }
    }
}

// MARK: - 36. security/unsafe-webview-or-tls

public struct UnsafeWebViewOrTLSRule: SourceRule {
    public let metadata = RuleMetadata(
        id: "security/unsafe-webview-or-tls",
        title: "Unsafe WKWebView bridge/inspection or unvalidated TLS trust bypass",
        category: .security,
        defaultSeverity: .warn,
        tags: ["webview", "network"],
        needs: [.sourceAST],
        scopeSupport: .fileLevel,
        confidence: .medium,
        scored: true,
        fixKinds: ["harden-webview-or-tls"],
        recommendation: "Validate WKScriptMessage frame/origin, guard isInspectable with #if DEBUG, block javascript: URLs, and never blindly accept untrusted TLS certificates.",
        explanation: "Unvalidated WKScriptMessageHandler bridges, production WebView inspection, javascript: URL loads, or unconditional URLCredential(trust:) acceptance expose apps to XSS and man-in-the-middle attacks."
    )

    public init() {}

    public var requiredSubstrings: [String] {
        ["javascript:", "userContentController", "isInspectable", "URLCredential(trust:"]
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

        override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
            guard let literal = ASTHelpers.simpleStringLiteral(ExprSyntax(node)),
                  !ASTHelpers.isInsidePreview(node)
            else {
                return .visitChildren
            }
            let lower = literal.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard lower.hasPrefix("javascript:") else {
                return .visitChildren
            }
            if lower == "javascript:" {
                let isConcatenated: Bool = {
                    if node.parent?.is(InfixOperatorExprSyntax.self) == true { return true }
                    if let list = node.parent?.as(ExprListSyntax.self) {
                        return list.contains { $0.as(BinaryOperatorExprSyntax.self)?.operator.text == "+" }
                    }
                    return false
                }()
                guard isConcatenated else { return .visitChildren }
            }
            findings.append(file.makeFinding(
                metadata: metadata,
                node: node,
                message: "Loading a `javascript:` URL in a WebView allows script injection.",
                fixSummary: "Block `javascript:` URL schemes and use explicit `evaluateJavaScript` with validated inputs.",
                fixSteps: ["Validate URL schemes (`https`) before loading in `WKWebView`."]
            ))
            return .visitChildren
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            guard let body = node.body else { return .visitChildren }
            let name = node.name.text
            let params = node.signature.parameterClause.parameters.map { $0.firstName.text }

            // WKScriptMessageHandler: `userContentController(_:didReceive:)`
            if name == "userContentController", params.contains("didReceive") {
                let bodyText = body.trimmedDescription
                let validatesOrigin = bodyText.contains("isMainFrame")
                    || bodyText.contains("securityOrigin")
                    || bodyText.contains("frameInfo")
                if !validatesOrigin {
                    findings.append(file.makeFinding(
                        metadata: metadata,
                        node: node,
                        message: "`WKScriptMessageHandler` (`userContentController(_:didReceive:)`) does not validate `message.frameInfo.isMainFrame` or `securityOrigin`.",
                        fixSummary: "Verify `message.frameInfo.isMainFrame` and allowed `securityOrigin.host` before handling messages.",
                        fixSteps: [
                            "Add `guard message.frameInfo.isMainFrame, allowedHosts.contains(message.frameInfo.securityOrigin.host) else { return }`.",
                        ]
                    ))
                }
            }

            // URLSessionDelegate TLS bypass: `urlSession(_:didReceive:completionHandler:)`
            if name == "urlSession", params.contains("didReceive"), !ASTHelpers.isInsideDebugIfConfig(node) {
                let bodyText = body.trimmedDescription
                if bodyText.contains("URLCredential(trust:") && bodyText.contains(".useCredential") {
                    let hasValidation = bodyText.contains("SecTrustEvaluate")
                        || bodyText.contains("SecTrustCopyCertificateChain")
                        || bodyText.contains("SecCertificate")
                        || bodyText.contains("publicKey")
                        || bodyText.contains("pinned")
                        || bodyText.contains("evaluateServerTrust")
                    if !hasValidation {
                        findings.append(file.makeFinding(
                            metadata: metadata,
                            node: node,
                            severity: .error,
                            message: "`urlSession(_:didReceive:completionHandler:)` accepts `URLCredential(trust:)` without certificate or trust validation, disabling TLS verification.",
                            fixSummary: "Remove unconditional trust acceptance or validate against pinned certificates/keys.",
                            fixSteps: [
                                "Use `.performDefaultHandling` unless implementing verified certificate/public-key pinning.",
                            ]
                        ))
                    }
                }
            }
            return .visitChildren
        }

        override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
            guard !ASTHelpers.isInsideDebugIfConfig(node) else { return .visitChildren }
            let elems = Array(node.elements)
            guard elems.count >= 3 else { return .visitChildren }
            for i in 1..<(elems.count - 1) where elems[i].is(AssignmentExprSyntax.self) {
                let lhs = elems[i - 1].trimmedDescription
                let rhs = elems[i + 1].trimmedDescription
                if (lhs == "isInspectable" || lhs.hasSuffix(".isInspectable")) && rhs == "true" {
                    findings.append(file.makeFinding(
                        metadata: metadata,
                        node: node,
                        message: "`isInspectable = true` enables Web Inspector on WKWebView outside `#if DEBUG`.",
                        fixSummary: "Wrap `isInspectable = true` in `#if DEBUG` so production builds cannot be inspected.",
                        fixSteps: ["Guard `webView.isInspectable = true` inside `#if DEBUG ... #endif`."]
                    ))
                }
            }
            return .visitChildren
        }
    }
}
