import Foundation

/// Content-addressed on-disk cache for single-file Swift source analysis results.
/// Keyed by `(toolVersion, fileContentHash, ruleConfigHash, fileContext, displayPath, deploymentKey)`.
public final class LintCache: @unchecked Sendable {
    public struct CachedFinding: Codable, Sendable {
        public let id: String
        public let fingerprint: String
        public let rule: String
        public let severity: String
        public let category: String
        public let tags: [String]
        public let fileContext: String
        public let filePath: String?
        public let line: Int?
        public let column: Int?
        public let endLine: Int?
        public let target: String?
        public let title: String
        public let message: String
        public let help: String
        public let confidence: String
        public let notScoredReason: String?
        public let fixKind: String
        public let fixSummary: String
        public let fixSteps: [String]
        public let locations: [String]

        public init(from finding: Finding) {
            self.id = finding.id
            self.fingerprint = finding.fingerprint
            self.rule = finding.rule
            self.severity = finding.severity.rawValue
            self.category = finding.category.rawValue
            self.tags = finding.tags
            self.fileContext = finding.fileContext.rawValue
            self.filePath = finding.filePath
            self.line = finding.line
            self.column = finding.column
            self.endLine = finding.endLine
            self.target = finding.target
            self.title = finding.title
            self.message = finding.message
            self.help = finding.help
            self.confidence = finding.confidence.rawValue
            self.notScoredReason = finding.notScoredReason
            self.fixKind = finding.fix.kind
            self.fixSummary = finding.fix.summary
            self.fixSteps = finding.fix.steps
            self.locations = finding.locations
        }

        public func toFinding() -> Finding? {
            guard let sev = Severity(rawValue: severity),
                  let cat = Pillar(rawValue: category),
                  let ctx = FileContext(rawValue: fileContext),
                  let conf = Confidence(rawValue: confidence)
            else { return nil }

            return Finding(
                id: id,
                fingerprint: fingerprint,
                rule: rule,
                severity: sev,
                category: cat,
                tags: tags,
                scopeKind: .fileLevel,
                fileContext: ctx,
                filePath: filePath,
                line: line,
                column: column,
                endLine: endLine,
                target: target,
                title: title,
                message: message,
                help: help,
                confidence: conf,
                notScoredReason: notScoredReason,
                fix: FindingFix(kind: fixKind, summary: fixSummary, steps: fixSteps),
                locations: locations
            )
        }
    }

    public struct Entry: Codable, Sendable {
        public let cacheFormatVersion: Int
        public let imports: [String]
        public let exportedImports: [String]
        public let requiredReasonAPIs: [String]
        public let findings: [CachedFinding]
        public let inlineSuppressed: [String: String]

        public static let currentFormatVersion = 3
    }

    public let directory: String?

    public init(directory: String? = LintCache.defaultDirectory()) {
        self.directory = directory.map { Paths.join($0, "lint-v\(Entry.currentFormatVersion)") }
        if let dir = self.directory {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
    }

    public static func defaultDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        ManifestLoader.defaultCacheDirectory(environment: environment)
    }

    public static func cacheKey(
        fileContentHash: String,
        ruleConfigHash: String,
        fileContext: FileContext,
        displayPath: String,
        deploymentKey: String
    ) -> String {
        let material = [
            "v\(Entry.currentFormatVersion)",
            SwiftDoctor.version,
            fileContentHash,
            ruleConfigHash,
            fileContext.rawValue,
            displayPath,
            deploymentKey,
        ].joined(separator: "\0")
        return SHA256.hexDigest(of: material)
    }

    public func read(key: String) -> Entry? {
        guard let dir = directory else { return nil }
        let file = Paths.join(dir, "\(key).json")
        guard let data = FileManager.default.contents(atPath: file) else { return nil }
        guard let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.cacheFormatVersion == Entry.currentFormatVersion
        else {
            return nil
        }
        return entry
    }

    public func write(_ entry: Entry, forKey key: String) {
        guard let dir = directory else { return }
        let file = Paths.join(dir, "\(key).json")
        guard let data = try? JSONEncoder().encode(entry) else { return }
        let temp = "\(file).\(UUID().uuidString).tmp"
        do {
            try data.write(to: URL(fileURLWithPath: temp), options: .atomic)
            _ = try? FileManager.default.removeItem(atPath: file)
            try FileManager.default.moveItem(atPath: temp, toPath: file)
        } catch {
            try? FileManager.default.removeItem(atPath: temp)
        }
    }
}
