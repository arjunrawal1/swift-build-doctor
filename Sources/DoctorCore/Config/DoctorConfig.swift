import Foundation

public enum ConfigError: Error, LocalizedError, Equatable {
    case invalidSyntax(path: String?, detail: String)
    case invalidValue(path: String?, key: String, detail: String)

    public var errorDescription: String? {
        switch self {
        case .invalidSyntax(let path, let detail):
            if let path {
                return "Invalid config at \(path): \(detail)"
            }
            return "Invalid config: \(detail)"
        case .invalidValue(let path, let key, let detail):
            if let path {
                return "Invalid config value for '\(key)' at \(path): \(detail)"
            }
            return "Invalid config value for '\(key)': \(detail)"
        }
    }
}

/// Complete, strongly typed representation of `doctor.config.json` / `doctor.config.jsonc`.
public struct DoctorConfig: Sendable, Equatable {
    public struct IgnoreOverride: Sendable, Equatable {
        public var files: [String]
        public var rules: [String]

        public init(files: [String], rules: [String]) {
            self.files = files
            self.rules = rules
        }
    }

    public struct AcceptedFinding: Sendable, Equatable {
        public var id: String
        public var reason: String?
        public var expires: String?

        public init(id: String, reason: String? = nil, expires: String? = nil) {
            self.id = id
            self.reason = reason
            self.expires = expires
        }

        /// Returns `true` when `expires` is a valid `YYYY-MM-DD` date strictly before `today`.
        public func isExpired(on today: String) -> Bool {
            guard let expires, !expires.isEmpty else { return false }
            return expires < today
        }
    }

    public struct IgnoreConfig: Sendable, Equatable {
        public var rules: [String]
        public var files: [String]
        public var targets: [String]
        public var tags: [String]
        public var overrides: [IgnoreOverride]
        public var findings: [AcceptedFinding]

        public init(
            rules: [String] = [],
            files: [String] = [],
            targets: [String] = [],
            tags: [String] = [],
            overrides: [IgnoreOverride] = [],
            findings: [AcceptedFinding] = []
        ) {
            self.rules = rules
            self.files = files
            self.targets = targets
            self.tags = tags
            self.overrides = overrides
            self.findings = findings
        }
    }

    public struct SurfaceDisplay: Sendable, Equatable {
        public var maxFindings: Int?
        public var showWarnings: Bool?
        public var includeAccepted: Bool?
        public var includeContexts: [FileContext]?

        public init(
            maxFindings: Int? = nil,
            showWarnings: Bool? = nil,
            includeAccepted: Bool? = nil,
            includeContexts: [FileContext]? = nil
        ) {
            self.maxFindings = maxFindings
            self.showWarnings = showWarnings
            self.includeAccepted = includeAccepted
            self.includeContexts = includeContexts
        }
    }

    public struct CIFailureSurface: Sendable, Equatable {
        public var blockOn: BlockingLevel?
        public var includeContexts: [FileContext]?

        public init(blockOn: BlockingLevel? = nil, includeContexts: [FileContext]? = nil) {
            self.blockOn = blockOn
            self.includeContexts = includeContexts
        }
    }

    public struct SurfacesConfig: Sendable, Equatable {
        public static let defaultContexts: [FileContext] = [.production, .project]

        public var cli: SurfaceDisplay
        public var prComment: SurfaceDisplay
        public var ciFailure: CIFailureSurface

        public init(
            cli: SurfaceDisplay = SurfaceDisplay(maxFindings: 3, showWarnings: true, includeAccepted: false, includeContexts: defaultContexts),
            prComment: SurfaceDisplay = SurfaceDisplay(maxFindings: 10, showWarnings: true, includeAccepted: false, includeContexts: defaultContexts),
            ciFailure: CIFailureSurface = CIFailureSurface(blockOn: .error, includeContexts: defaultContexts)
        ) {
            self.cli = cli
            self.prComment = prComment
            self.ciFailure = ciFailure
        }
    }

    public struct Thresholds: Sendable, Equatable {
        public var slowTypeCheckMs: Int
        public var oversizedModuleShare: Double
        public var oversizedModuleMinLines: Int
        public var maxDynamicFrameworks: Int
        public var looseAssetMaxBytes: Int
        public var giantViewLines: Int
        public var highComplexity: Int
        public var generatedCodeMinLines: Int
        public var thirdPartyMinShare: Double

        public init(
            slowTypeCheckMs: Int = 300,
            oversizedModuleShare: Double = 0.08,
            oversizedModuleMinLines: Int = 2000,
            maxDynamicFrameworks: Int = 6,
            looseAssetMaxBytes: Int = 51_200,
            giantViewLines: Int = 120,
            highComplexity: Int = 15,
            generatedCodeMinLines: Int = 5000,
            thirdPartyMinShare: Double = 0.01
        ) {
            self.slowTypeCheckMs = slowTypeCheckMs
            self.oversizedModuleShare = oversizedModuleShare
            self.oversizedModuleMinLines = oversizedModuleMinLines
            self.maxDynamicFrameworks = maxDynamicFrameworks
            self.looseAssetMaxBytes = looseAssetMaxBytes
            self.giantViewLines = giantViewLines
            self.highComplexity = highComplexity
            self.generatedCodeMinLines = generatedCodeMinLines
            self.thirdPartyMinShare = thirdPartyMinShare
        }
    }

    public var sourcePath: String?
    public var schemaURL: String?
    public var rootDir: String?
    public var schemes: [String]?
    public var configuration: String?
    public var basis: BuildBasis?
    public var blocking: BlockingLevel
    public var warnings: Bool
    public var scope: String
    public var base: String
    public var verbose: Bool
    public var respectInlineDisables: Bool
    public var categories: [Pillar: RuleSetting]
    public var rules: [String: RuleSetting]
    public var ignore: IgnoreConfig
    public var surfaces: SurfacesConfig
    public var thresholds: Thresholds

    public init(
        sourcePath: String? = nil,
        schemaURL: String? = nil,
        rootDir: String? = nil,
        schemes: [String]? = nil,
        configuration: String? = nil,
        basis: BuildBasis? = nil,
        blocking: BlockingLevel = .error,
        warnings: Bool = true,
        scope: String = "all",
        base: String = "origin/main",
        verbose: Bool = false,
        respectInlineDisables: Bool = true,
        categories: [Pillar: RuleSetting] = [:],
        rules: [String: RuleSetting] = [:],
        ignore: IgnoreConfig = IgnoreConfig(),
        surfaces: SurfacesConfig = SurfacesConfig(),
        thresholds: Thresholds = Thresholds()
    ) {
        self.sourcePath = sourcePath
        self.schemaURL = schemaURL
        self.rootDir = rootDir
        self.schemes = schemes
        self.configuration = configuration
        self.basis = basis
        self.blocking = blocking
        self.warnings = warnings
        self.scope = scope
        self.base = base
        self.verbose = verbose
        self.respectInlineDisables = respectInlineDisables
        self.categories = categories
        self.rules = rules
        self.ignore = ignore
        self.surfaces = surfaces
        self.thresholds = thresholds
    }

    public static let defaultConfig = DoctorConfig()

    public static let configFilenames = ["doctor.config.json", "doctor.config.jsonc"]

    /// Walks up from `directory` until a `doctor.config.json` or `doctor.config.jsonc` is found.
    public static func discover(startingAt directory: String) -> String? {
        let fileManager = FileManager.default
        var current = URL(fileURLWithPath: directory).standardizedFileURL
        while true {
            for name in configFilenames {
                let candidate = current.appendingPathComponent(name).path
                if fileManager.fileExists(atPath: candidate) {
                    return candidate
                }
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                return nil
            }
            current = parent
        }
    }

    /// Loads the nearest `doctor.config.json` / `.jsonc` walking up from `directory`,
    /// or returns `.defaultConfig` when none exists.
    public static func load(startingAt directory: String) throws -> DoctorConfig {
        guard let path = discover(startingAt: directory) else {
            return .defaultConfig
        }
        return try load(fileAt: path)
    }

    public static func load(fileAt path: String) throws -> DoctorConfig {
        let text: String
        do {
            text = try String(contentsOfFile: path, encoding: .utf8)
        } catch {
            throw ConfigError.invalidSyntax(path: path, detail: error.localizedDescription)
        }
        return try parse(text: text, sourcePath: path)
    }

    public static func parse(text: String, sourcePath: String? = nil) throws -> DoctorConfig {
        let root = try JSONC.parseNodeObject(text, sourcePath: sourcePath)
        var config = DoctorConfig(sourcePath: sourcePath)

        config.schemaURL = try optionalString(root, "$schema", path: sourcePath)
        config.rootDir = try optionalString(root, "rootDir", path: sourcePath)
        config.schemes = try optionalStringArray(root, "schemes", path: sourcePath)
        config.configuration = try optionalString(root, "configuration", path: sourcePath)

        if let rawBasis = try optionalString(root, "basis", path: sourcePath) {
            guard let parsed = BuildBasis(rawValue: rawBasis.lowercased()) else {
                throw ConfigError.invalidValue(path: sourcePath, key: "basis", detail: "expected static, log, or measured")
            }
            config.basis = parsed
        }
        if let rawBlocking = try optionalString(root, "blocking", path: sourcePath) {
            guard let parsed = BlockingLevel(rawValue: rawBlocking.lowercased()) else {
                throw ConfigError.invalidValue(path: sourcePath, key: "blocking", detail: "expected error, warning, or none")
            }
            config.blocking = parsed
        }
        if let warnings = try optionalBool(root, "warnings", path: sourcePath) {
            config.warnings = warnings
        }
        if let scope = try optionalString(root, "scope", path: sourcePath) {
            let validScopes: Set<String> = ["full", "files", "changed", "lines", "all", "diff"]
            guard validScopes.contains(scope) else {
                throw ConfigError.invalidValue(path: sourcePath, key: "scope", detail: "expected full, files, changed, lines, all, or diff")
            }
            config.scope = scope
        }
        if let base = try optionalString(root, "base", path: sourcePath) {
            config.base = base
        }
        if let verbose = try optionalBool(root, "verbose", path: sourcePath) {
            config.verbose = verbose
        }
        if let respect = try optionalBool(root, "respectInlineDisables", path: sourcePath) {
            config.respectInlineDisables = respect
        }

        if let dict = try optionalObject(root, "categories", path: sourcePath) {
            for (key, value) in dict {
                guard let pillar = Pillar.parse(key) else {
                    throw ConfigError.invalidValue(path: sourcePath, key: "categories.\(key)", detail: "unknown category '\(key)'")
                }
                guard case let .string(rawSetting) = value,
                      let setting = RuleSetting(rawValue: rawSetting.lowercased())
                else {
                    throw ConfigError.invalidValue(path: sourcePath, key: "categories.\(key)", detail: "expected off, warn, or error")
                }
                config.categories[pillar] = setting
            }
        }

        if let dict = try optionalObject(root, "rules", path: sourcePath) {
            for (key, value) in dict {
                guard case let .string(rawSetting) = value,
                      let setting = RuleSetting(rawValue: rawSetting.lowercased())
                else {
                    throw ConfigError.invalidValue(path: sourcePath, key: "rules.\(key)", detail: "expected off, warn, or error")
                }
                config.rules[key] = setting
            }
        }

        if let dict = try optionalObject(root, "ignore", path: sourcePath) {
            config.ignore.rules = try optionalStringArray(dict, "rules", path: sourcePath) ?? []
            config.ignore.files = try optionalStringArray(dict, "files", path: sourcePath) ?? []
            config.ignore.targets = try optionalStringArray(dict, "targets", path: sourcePath) ?? []
            config.ignore.tags = try optionalStringArray(dict, "tags", path: sourcePath) ?? []

            if let rawOverrides = dict["overrides"], rawOverrides != .null {
                guard case let .array(items) = rawOverrides else {
                    throw ConfigError.invalidValue(path: sourcePath, key: "ignore.overrides", detail: "expected array of objects")
                }
                for (index, itemNode) in items.enumerated() {
                    guard case let .object(item) = itemNode else {
                        throw ConfigError.invalidValue(path: sourcePath, key: "ignore.overrides[\(index)]", detail: "expected object")
                    }
                    let files = try optionalStringArray(item, "files", path: sourcePath) ?? []
                    let rules: [String]
                    if let arr = (try? optionalStringArray(item, "rules", path: sourcePath)) ?? nil {
                        rules = arr
                    } else if let rulesObj = try optionalObject(item, "rules", path: sourcePath) {
                        var disabled = [String]()
                        for (ruleKey, settingNode) in rulesObj {
                            guard case let .string(rawSetting) = settingNode,
                                  let setting = RuleSetting(rawValue: rawSetting.lowercased())
                            else {
                                throw ConfigError.invalidValue(path: sourcePath, key: "ignore.overrides[\(index)].rules.\(ruleKey)", detail: "expected off, warn, or error")
                            }
                            if setting == .off {
                                disabled.append(ruleKey)
                            }
                        }
                        rules = disabled.sorted()
                    } else {
                        rules = []
                    }
                    if files.isEmpty || rules.isEmpty {
                        throw ConfigError.invalidValue(
                            path: sourcePath,
                            key: "ignore.overrides[\(index)]",
                            detail: "each override must specify non-empty 'files' and 'rules'"
                        )
                    }
                    config.ignore.overrides.append(IgnoreOverride(files: files, rules: rules))
                }
            }

            if let rawFindings = dict["findings"], rawFindings != .null {
                guard case let .array(items) = rawFindings else {
                    throw ConfigError.invalidValue(path: sourcePath, key: "ignore.findings", detail: "expected array of objects")
                }
                for (index, itemNode) in items.enumerated() {
                    guard case let .object(item) = itemNode else {
                        throw ConfigError.invalidValue(path: sourcePath, key: "ignore.findings[\(index)]", detail: "expected object")
                    }
                    guard let id = try optionalString(item, "id", path: sourcePath), !id.isEmpty else {
                        throw ConfigError.invalidValue(
                            path: sourcePath,
                            key: "ignore.findings[\(index)].id",
                            detail: "expected non-empty string"
                        )
                    }
                    let reason = try optionalString(item, "reason", path: sourcePath)
                    let expires = try optionalString(item, "expires", path: sourcePath)
                    if let expires, !isValidISODate(expires) {
                        throw ConfigError.invalidValue(
                            path: sourcePath,
                            key: "ignore.findings[\(index)].expires",
                            detail: "expected YYYY-MM-DD date"
                        )
                    }
                    config.ignore.findings.append(AcceptedFinding(id: id, reason: reason, expires: expires))
                }
            }
        }

        if let dict = try optionalObject(root, "surfaces", path: sourcePath) {
            if let cliDict = try optionalObject(dict, "cli", path: sourcePath) {
                config.surfaces.cli = try parseSurfaceDisplay(cliDict, fallback: config.surfaces.cli, path: sourcePath)
            }
            if let prDict = try optionalObject(dict, "prComment", path: sourcePath) {
                config.surfaces.prComment = try parseSurfaceDisplay(prDict, fallback: config.surfaces.prComment, path: sourcePath)
            }
            if let ciDict = try optionalObject(dict, "ciFailure", path: sourcePath) {
                if let rawBlockOn = try optionalString(ciDict, "blockOn", path: sourcePath) {
                    guard let level = BlockingLevel(rawValue: rawBlockOn.lowercased()) else {
                        throw ConfigError.invalidValue(path: sourcePath, key: "surfaces.ciFailure.blockOn", detail: "expected error, warning, or none")
                    }
                    config.surfaces.ciFailure.blockOn = level
                }
                if let contexts = try parseFileContexts(ciDict, key: "includeContexts", path: sourcePath) {
                    config.surfaces.ciFailure.includeContexts = contexts
                }
            }
        }

        if let dict = try optionalObject(root, "thresholds", path: sourcePath) {
            if let v = try optionalInt(dict, "slowTypeCheckMs", path: sourcePath) { config.thresholds.slowTypeCheckMs = v }
            if let v = try optionalDouble(dict, "oversizedModuleShare", path: sourcePath) { config.thresholds.oversizedModuleShare = v }
            if let v = try optionalInt(dict, "oversizedModuleMinLines", path: sourcePath) { config.thresholds.oversizedModuleMinLines = v }
            if let v = try optionalInt(dict, "maxDynamicFrameworks", path: sourcePath) { config.thresholds.maxDynamicFrameworks = v }
            if let v = try optionalInt(dict, "looseAssetMaxBytes", path: sourcePath) { config.thresholds.looseAssetMaxBytes = v }
            if let v = try optionalInt(dict, "giantViewLines", path: sourcePath) { config.thresholds.giantViewLines = v }
            if let v = try optionalInt(dict, "highComplexity", path: sourcePath) { config.thresholds.highComplexity = v }
            if let v = try optionalInt(dict, "generatedCodeMinLines", path: sourcePath) { config.thresholds.generatedCodeMinLines = v }
            if let v = try optionalDouble(dict, "thirdPartyMinShare", path: sourcePath) { config.thresholds.thirdPartyMinShare = v }
        }

        // If ciFailure.blockOn was explicitly set and top-level blocking was omitted, honor ciFailure.blockOn.
        if root["blocking"] == nil, let blockOn = config.surfaces.ciFailure.blockOn {
            config.blocking = blockOn
        }

        return config
    }

    /// Resolves the effective setting for a rule, accounting for `ignore.rules`, `ignore.tags`,
    /// `rules[id]`, `categories[pillar]`, and the rule's defaults.
    public func effectiveSetting(for metadata: RuleMetadata, registry: RuleRegistry) -> RuleSetting {
        let shortName = metadata.id.split(separator: "/", maxSplits: 1).last.map(String.init) ?? metadata.id

        for ignored in ignore.rules {
            if ignored == metadata.id || ignored == shortName || registry.resolveRuleID(ignored) == metadata.id {
                return .off
            }
        }

        for (key, setting) in rules {
            if key == metadata.id || key == shortName || registry.resolveRuleID(key) == metadata.id {
                return setting
            }
        }

        if !ignore.tags.isEmpty {
            let ignoredTagSet = Set(ignore.tags.map { $0.lowercased() })
            if metadata.tags.contains(where: { ignoredTagSet.contains($0.lowercased()) }) {
                return .off
            }
        }

        if let categorySetting = categories[metadata.category] {
            return categorySetting
        }

        if !metadata.defaultEnabled {
            return .off
        }
        return metadata.defaultSeverity == .error ? .error : .warn
    }

    /// Returns whether a finding matches `ignore.files`, `ignore.targets`, or `ignore.overrides`.
    public func isIgnoredByScope(finding: Finding, projectRoot: String, registry: RuleRegistry) -> Bool {
        if let target = finding.target, !ignore.targets.isEmpty {
            if ignore.targets.contains(where: { $0 == target || GlobMatcher.matches(pattern: $0, path: target) }) {
                return true
            }
        }

        let candidatePaths: [String] = {
            var paths = [String]()
            if let filePath = finding.filePath {
                paths.append(relativePath(filePath, root: projectRoot))
            }
            for location in finding.locations {
                let stripped = location.split(separator: ":", maxSplits: 1).first.map(String.init) ?? location
                paths.append(relativePath(stripped, root: projectRoot))
            }
            return paths
        }()

        if !candidatePaths.isEmpty && !ignore.files.isEmpty {
            if candidatePaths.allSatisfy({ path in
                ignore.files.contains { GlobMatcher.matches(pattern: $0, path: path) }
            }) {
                return true
            }
        }

        if !candidatePaths.isEmpty && !ignore.overrides.isEmpty {
            let shortName = finding.rule.split(separator: "/", maxSplits: 1).last.map(String.init) ?? finding.rule
            for override in ignore.overrides {
                let matchesRule = override.rules.contains { candidate in
                    candidate == finding.rule
                        || candidate == shortName
                        || registry.resolveRuleID(candidate) == finding.rule
                }
                guard matchesRule else { continue }
                if candidatePaths.allSatisfy({ path in
                    override.files.contains { GlobMatcher.matches(pattern: $0, path: path) }
                }) {
                    return true
                }
            }
        }

        return false
    }

    /// Returns the matching active (non-expired) `AcceptedFinding` entry if the finding is accepted.
    public func acceptedEntry(for finding: Finding, today: String) -> AcceptedFinding? {
        for entry in ignore.findings where entry.id == finding.id || entry.id == finding.fingerprint {
            if !entry.isExpired(on: today) {
                return entry
            }
        }
        return nil
    }

    /// Today's UTC date formatted as `YYYY-MM-DD`, for deterministic expiry comparisons.
    public static func currentISODate(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: now)
    }

    private func relativePath(_ path: String, root: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        return path
    }

    private static func parseSurfaceDisplay(
        _ dict: [String: JSONC.Node],
        fallback: SurfaceDisplay,
        path: String?
    ) throws -> SurfaceDisplay {
        SurfaceDisplay(
            maxFindings: try optionalInt(dict, "maxFindings", path: path) ?? fallback.maxFindings,
            showWarnings: try optionalBool(dict, "showWarnings", path: path) ?? fallback.showWarnings,
            includeAccepted: try optionalBool(dict, "includeAccepted", path: path) ?? fallback.includeAccepted,
            includeContexts: try parseFileContexts(dict, key: "includeContexts", path: path) ?? fallback.includeContexts
        )
    }

    private static func parseFileContexts(
        _ dict: [String: JSONC.Node],
        key: String,
        path: String?
    ) throws -> [FileContext]? {
        guard let rawList = try optionalStringArray(dict, key, path: path) else { return nil }
        var result = [FileContext]()
        for item in rawList {
            guard let ctx = FileContext(rawValue: item.lowercased()) else {
                throw ConfigError.invalidValue(path: path, key: key, detail: "unknown fileContext '\(item)'")
            }
            result.append(ctx)
        }
        return result
    }

    private static func isValidISODate(_ value: String) -> Bool {
        let parts = value.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2 else {
            return false
        }
        return parts.allSatisfy { Int($0) != nil }
    }

    private static func optionalObject(_ dict: [String: JSONC.Node], _ key: String, path: String?) throws -> [String: JSONC.Node]? {
        guard let raw = dict[key], raw != .null else { return nil }
        guard case let .object(value) = raw else {
            throw ConfigError.invalidValue(path: path, key: key, detail: "expected object")
        }
        return value
    }

    private static func optionalString(_ dict: [String: JSONC.Node], _ key: String, path: String?) throws -> String? {
        guard let raw = dict[key], raw != .null else { return nil }
        guard case let .string(value) = raw else {
            throw ConfigError.invalidValue(path: path, key: key, detail: "expected string")
        }
        return value
    }

    private static func optionalBool(_ dict: [String: JSONC.Node], _ key: String, path: String?) throws -> Bool? {
        guard let raw = dict[key], raw != .null else { return nil }
        guard case let .bool(value) = raw else {
            throw ConfigError.invalidValue(path: path, key: key, detail: "expected boolean")
        }
        return value
    }

    private static func optionalInt(_ dict: [String: JSONC.Node], _ key: String, path: String?) throws -> Int? {
        guard let raw = dict[key], raw != .null else { return nil }
        guard case let .integer(value) = raw else {
            throw ConfigError.invalidValue(path: path, key: key, detail: "expected integer")
        }
        return value
    }

    private static func optionalDouble(_ dict: [String: JSONC.Node], _ key: String, path: String?) throws -> Double? {
        guard let raw = dict[key], raw != .null else { return nil }
        switch raw {
        case let .number(value):
            return value
        case let .integer(value):
            return Double(value)
        default:
            throw ConfigError.invalidValue(path: path, key: key, detail: "expected number")
        }
    }

    private static func optionalStringArray(_ dict: [String: JSONC.Node], _ key: String, path: String?) throws -> [String]? {
        guard let raw = dict[key], raw != .null else { return nil }
        guard case let .array(nodes) = raw else {
            throw ConfigError.invalidValue(path: path, key: key, detail: "expected array of strings")
        }
        var result = [String]()
        result.reserveCapacity(nodes.count)
        for node in nodes {
            guard case let .string(value) = node else {
                throw ConfigError.invalidValue(path: path, key: key, detail: "expected array of strings")
            }
            result.append(value)
        }
        return result
    }
}
