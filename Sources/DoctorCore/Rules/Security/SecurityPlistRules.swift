import Foundation

// MARK: - 33. security/ats-arbitrary-loads

public struct ATSArbitraryLoadsRule: Rule {
    public let metadata = RuleMetadata(
        id: "security/ats-arbitrary-loads",
        title: "Insecure App Transport Security (ATS) configuration in Info.plist",
        category: .security,
        defaultSeverity: .error,
        tags: ["network"],
        needs: [.plist],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["harden-ats-plist"],
        recommendation: "Remove NSAllowsArbitraryLoads / unscoped NSAllowsArbitraryLoadsInWebContent and enforce TLS 1.2+ in Info.plist.",
        explanation: "Global App Transport Security bypasses (`NSAllowsArbitraryLoads = YES`) or TLS versions below 1.2 allow cleartext HTTP traffic and weak ciphers, failing OWASP MASVS-NETWORK and iOS runtime hardening."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        var findings = [Finding]()
        var seenPlists = Set<String>()

        for moduleID in context.summary.scope.modules {
            guard let module = context.model.modules[moduleID],
                  module.origin.isFirstParty,
                  module.kind != .tests
            else { continue }

            var candidatePlists = [String]()
            if let plist = module.infoPlistPath {
                candidatePlists.append(plist)
            }
            for res in module.resources where URL(fileURLWithPath: res).lastPathComponent.lowercased() == "info.plist" {
                candidatePlists.append(res)
            }

            for plistPath in candidatePlists where seenPlists.insert(plistPath).inserted {
                guard let dict = Self.readPlistDictionary(at: plistPath),
                      let ats = dict["NSAppTransportSecurity"] as? [String: Any]
                else { continue }

                let display = context.model.displayPath(plistPath)
                let issues = Self.inspectATS(ats)
                for issue in issues {
                    findings.append(Finding(
                        id: "security/ats-arbitrary-loads::\(FindingID.slug(module.name))-\(issue.slug)",
                        rule: metadata.id,
                        severity: .error,
                        category: .security,
                        tags: metadata.tags,
                        scopeKind: .wholeScheme,
                        fileContext: .project,
                        filePath: display,
                        target: module.name,
                        title: issue.title,
                        message: "\(display) (\(module.name)): \(issue.detail)",
                        help: metadata.recommendation,
                        confidence: .high,
                        evidence: .object([
                            ("plist", .string(display)),
                            ("target", .string(module.name)),
                            ("issue", .string(issue.slug)),
                        ]),
                        fix: FindingFix(
                            kind: "harden-ats-plist",
                            summary: issue.fix,
                            steps: [issue.fix]
                        ),
                        locations: [display]
                    ))
                }
            }
        }

        return RuleOutput(findings: findings)
    }

    struct ATSIssue {
        let slug: String
        let title: String
        let detail: String
        let fix: String
    }

    static func inspectATS(_ ats: [String: Any]) -> [ATSIssue] {
        var issues = [ATSIssue]()
        if (ats["NSAllowsArbitraryLoads"] as? Bool) == true {
            issues.append(ATSIssue(
                slug: "allows-arbitrary-loads",
                title: "Info.plist enables NSAllowsArbitraryLoads = YES",
                detail: "NSAppTransportSecurity sets NSAllowsArbitraryLoads = YES, disabling App Transport Security globally.",
                fix: "Remove NSAllowsArbitraryLoads and scope any legacy exceptions narrowly under NSExceptionDomains."
            ))
        }
        let exceptions = ats["NSExceptionDomains"] as? [String: Any] ?? [:]
        if (ats["NSAllowsArbitraryLoadsInWebContent"] as? Bool) == true && exceptions.isEmpty {
            issues.append(ATSIssue(
                slug: "arbitrary-loads-web-content",
                title: "Info.plist enables NSAllowsArbitraryLoadsInWebContent without scoped exceptions",
                detail: "NSAllowsArbitraryLoadsInWebContent = YES allows cleartext HTTP in WKWebView without scoped NSExceptionDomains.",
                fix: "Remove NSAllowsArbitraryLoadsInWebContent or restrict HTTP to specific NSExceptionDomains."
            ))
        }
        for (domain, rawEntry) in exceptions.sorted(by: { $0.key < $1.key }) {
            guard let entry = rawEntry as? [String: Any] else { continue }
            if let tls = entry["NSExceptionMinimumTLSVersion"] as? String,
               tls == "TLSv1.0" || tls == "TLSv1.1"
            {
                issues.append(ATSIssue(
                    slug: "weak-tls-\(FindingID.slug(domain))",
                    title: "ATS exception for \(domain) allows \(tls) (below TLSv1.2)",
                    detail: "NSExceptionDomains[\"\(domain)\"] sets NSExceptionMinimumTLSVersion to \(tls).",
                    fix: "Upgrade \(domain) to TLS 1.2 or TLS 1.3 and remove the weak NSExceptionMinimumTLSVersion override."
                ))
            }
        }
        return issues
    }

    static func readPlistDictionary(at path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }
}

// MARK: - 37. security/missing-privacy-manifest

public struct MissingPrivacyManifestRule: Rule {
    public let metadata = RuleMetadata(
        id: "security/missing-privacy-manifest",
        title: "Required Reason API used without PrivacyInfo.xcprivacy declaration",
        category: .security,
        defaultSeverity: .warn,
        tags: ["privacy"],
        needs: [.plist, .sourceAST],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["update-privacy-manifest"],
        recommendation: "Declare matching NSPrivacyAccessedAPITypes reason codes in PrivacyInfo.xcprivacy (Apple TN3183).",
        explanation: "Apple App Store Connect requires apps and SDKs calling Required Reason APIs (UserDefaults, file timestamps, system boot time, disk space, active keyboards) to declare them in PrivacyInfo.xcprivacy."
    )

    public init() {}

    private static let appleAppPlatforms: Set<String> = ["ios", "tvos", "watchos", "visionos", "macos"]

    public func run(context: RuleContext) -> RuleOutput {
        let model = context.model
        let scopedFirstParty = context.summary.scope.modules.compactMap { model.modules[$0] }.filter {
            $0.origin.isFirstParty && $0.kind != .tests
        }

        // Only apply when the scheme builds an Apple app/extension/framework target.
        let hasAppleAppTarget = scopedFirstParty.contains { mod in
            let isApplePlatform = mod.platform.map { Self.appleAppPlatforms.contains($0.lowercased()) } ?? false
            let isAppOrExt = mod.kind == .application || mod.kind == .appExtension
            return isApplePlatform || isAppOrExt
        }
        guard hasAppleAppTarget else { return RuleOutput() }

        // Gather all Required Reason APIs used across first-party non-test modules.
        var usedAPIs = Set<RequiredReasonAPICategory>()
        if let precomputed = context.sourceAnalysis?.requiredReasonAPIsByModule {
            for mod in scopedFirstParty {
                if let apis = precomputed[mod.id] {
                    usedAPIs.formUnion(apis)
                }
            }
        } else {
            for mod in scopedFirstParty {
                for src in mod.sources where src.language == .swift {
                    if let content = try? String(contentsOfFile: src.path, encoding: .utf8) {
                        usedAPIs.formUnion(RequiredReasonAPIDetector.detect(in: content, imports: []))
                    }
                }
            }
        }

        guard !usedAPIs.isEmpty else { return RuleOutput() }

        // Locate and read all PrivacyInfo.xcprivacy files in scoped resources or repository root.
        let manifests = findPrivacyManifests(model: model, scopedModules: scopedFirstParty)
        var declaredTypes = Set<String>()
        for manifestPath in manifests {
            declaredTypes.formUnion(Self.declaredAPITypes(inPlistAt: manifestPath))
        }

        let missing = usedAPIs.filter { !declaredTypes.contains($0.rawValue) }.sorted { $0.rawValue < $1.rawValue }
        guard !missing.isEmpty else { return RuleOutput() }

        let displayManifest = manifests.first.map { model.displayPath($0) } ?? "PrivacyInfo.xcprivacy"
        let missingNames = missing.map(\.displayName).joined(separator: ", ")
        let finding = Finding(
            id: "security/missing-privacy-manifest::missing-apis",
            rule: metadata.id,
            severity: metadata.defaultSeverity,
            category: .security,
            tags: metadata.tags,
            scopeKind: .wholeScheme,
            fileContext: .project,
            filePath: displayManifest,
            title: manifests.isEmpty
                ? "Missing PrivacyInfo.xcprivacy for \(missing.count) Required Reason \(missing.count == 1 ? "API" : "APIs") (\(missingNames))"
                : "PrivacyInfo.xcprivacy missing \(missing.count) Required Reason \(missing.count == 1 ? "API" : "APIs") (\(missingNames))",
            message: "Code uses Apple Required Reason \(missing.count == 1 ? "API" : "APIs") (\(missingNames)) without matching NSPrivacyAccessedAPITypes entries in PrivacyInfo.xcprivacy.",
            help: metadata.recommendation,
            confidence: .high,
            evidence: .object([
                ("missingCategories", .strings(missing.map(\.rawValue))),
                ("manifestsFound", .strings(manifests.map { model.displayPath($0) })),
            ]),
            fix: FindingFix(
                kind: "update-privacy-manifest",
                summary: "Add \(missing.map(\.rawValue).joined(separator: ", ")) to PrivacyInfo.xcprivacy with valid reason codes.",
                steps: [
                    manifests.isEmpty
                        ? "Create a `PrivacyInfo.xcprivacy` file and include it in your target's bundle resources."
                        : "Open `\(displayManifest)` and add entries to `NSPrivacyAccessedAPITypes`.",
                    "Declare approved reason codes for: \(missing.map(\.rawValue).joined(separator: ", ")).",
                ]
            ),
            locations: [displayManifest]
        )
        return RuleOutput(findings: [finding])
    }

    private func findPrivacyManifests(model: BuildModel, scopedModules: [Module]) -> [String] {
        var found = Set<String>()
        for mod in scopedModules {
            for res in mod.resources where res.lowercased().hasSuffix("privacyinfo.xcprivacy") {
                if Paths.isFile(res) {
                    found.insert(Paths.normalize(res))
                }
            }
        }
        // Fallback shallow search under repo root (skipping build/vendor/checkout dirs).
        if found.isEmpty {
            let skip: Set<String> = [".git", ".build", "DerivedData", "SourcePackages", "Vendor", "Fixtures", "Pods", "Carthage"]
            if let enumerator = FileManager.default.enumerator(atPath: model.root) {
                while let rel = enumerator.nextObject() as? String {
                    let last = rel.split(separator: "/").last.map(String.init) ?? rel
                    if skip.contains(last) {
                        enumerator.skipDescendants()
                        continue
                    }
                    if last.lowercased() == "privacyinfo.xcprivacy" {
                        let abs = Paths.normalize(Paths.join(model.root, rel))
                        if Paths.isFile(abs) {
                            found.insert(abs)
                        }
                    }
                }
            }
        }
        return found.sorted()
    }

    static func declaredAPITypes(inPlistAt path: String) -> Set<String> {
        guard let dict = ATSArbitraryLoadsRule.readPlistDictionary(at: path),
              let entries = dict["NSPrivacyAccessedAPITypes"] as? [[String: Any]]
        else {
            return []
        }
        var types = Set<String>()
        for entry in entries {
            if let apiType = entry["NSPrivacyAccessedAPIType"] as? String, !apiType.isEmpty {
                types.insert(apiType)
            }
        }
        return types
    }
}
