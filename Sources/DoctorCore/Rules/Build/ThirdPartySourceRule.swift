import Foundation

/// Flags third-party Swift packages compiled from source, prioritizing those with known prebuilt binaries.
public struct ThirdPartySourceRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/third-party-source",
        title: "Third-party packages compiled from source",
        category: .build,
        defaultSeverity: .error,
        tags: ["spm", "ci", "xcframework", "cold-build"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["replace-package-url", "binary-wrapper-package"],
        recommendation: "Switch heavy third-party packages with official XCFramework releases to prebuilt binaries so cold builds skip recompiling them.",
        explanation: "Every clean CI build and DerivedData wipe compiles third-party Swift packages from scratch alongside your app code. Switching packages that publish official prebuilt XCFrameworks removes that compile work permanently without changing runtime behavior."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let totalLines = max(context.summary.totals.swiftLines, 1)
        let minShare = context.config.thresholds.thirdPartyMinShare
        let packagesByID = Dictionary(context.model.packages.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        let weightedSharesByPackage = BuildCostCalibration.normalizedPackageCompileShares(
            model: context.model,
            summary: context.summary,
            importsByModule: context.sourceAnalysis?.importsByModule
        )

        let thirdParty = context.summary.packages
            .filter { $0.origin == .remotePackage && $0.statistics.swiftLines > 0 }
            .sorted { lhs, rhs in
                if lhs.statistics.swiftLines != rhs.statistics.swiftLines {
                    return lhs.statistics.swiftLines > rhs.statistics.swiftLines
                }
                return lhs.identity < rhs.identity
            }

        var findings = [Finding]()
        var smallNoBinary = [ScopeSummary.PackageEntry]()
        let swiftInterfaceNote = "Note: XCFrameworks built with older Swift toolchains can add .swiftinterface compile overhead on newer Swift compilers; verify clean build times after switching."

        for pkg in thirdParty {
            let rawLineShare = Double(pkg.statistics.swiftLines) / Double(totalLines)
            let workShare = weightedSharesByPackage[pkg.identity] ?? rawLineShare
            let manifest = packagesByID[pkg.identity]
            let prebuilt = PrebuiltBinaryRegistry.lookup(
                identity: pkg.identity,
                location: manifest?.pin?.location,
                version: pkg.version ?? manifest?.pin?.version,
                online: context.online
            )

            if let prebuilt {
                guard rawLineShare >= minShare else { continue }
                let percent = rawLineShare * 100.0
                let (coldCost, coldTaskSeconds) = BuildCostCalibration.coldCost(
                    share: workShare,
                    context: context,
                    staticBasis: "compile-density-weighted Swift share",
                    note: "Replaced by prebuilt \(prebuilt.distributionName)"
                )
                let evidence: JSONValue = .object([
                    ("package", .string(pkg.identity)),
                    ("version", .optional(pkg.version)),
                    ("modules", .integer(pkg.modules)),
                    ("swiftFiles", .integer(pkg.statistics.swiftFiles)),
                    ("swiftLines", .integer(pkg.statistics.swiftLines)),
                    ("share", .fraction(rawLineShare)),
                    ("weightedWorkShare", .fraction(workShare)),
                    ("prebuiltDistribution", .string(prebuilt.distributionName)),
                    ("prebuiltURL", .string(prebuilt.distributionURL)),
                    ("registrySource", .string(prebuilt.source)),
                ])
                findings.append(Finding(
                    id: "\(metadata.id)::\(FindingID.slug(pkg.identity))",
                    rule: metadata.id,
                    severity: .error,
                    category: .build,
                    tags: metadata.tags,
                    scopeKind: .wholeScheme,
                    fileContext: .project,
                    target: pkg.identity,
                    title: "\(pkg.identity) compiles from source (\(Self.formatPercent(percent)) of Swift lines)",
                    message: "\(pkg.identity) contributes \(Self.formatLines(pkg.statistics.swiftLines)) Swift lines across \(pkg.modules) \(pkg.modules == 1 ? "module" : "modules") (\(Self.formatPercent(percent)) of compiled Swift), and publishes an official prebuilt binary (\(prebuilt.distributionName)).",
                    help: "\(prebuilt.summary) \(swiftInterfaceNote)",
                    confidence: .high,
                    evidence: evidence,
                    cost: FindingCost(cold: coldCost, incremental: IncrementalCost(note: "Minimal incremental cost once built; dominates clean builds and CI")),
                    scoringInput: FindingScoringInput(
                        coldWorkShare: workShare,
                        coldSeconds: coldTaskSeconds,
                        position: .parallel,
                        confidenceFactor: Confidence.high.scoreFactor
                    ),
                    fix: FindingFix(kind: prebuilt.fixKind, summary: prebuilt.summary, steps: prebuilt.steps + [swiftInterfaceNote]),
                    docs: metadata.docs,
                    locations: manifest.map { [Paths.relativePath($0.directory, to: context.model.root)] } ?? []
                ))
            } else if rawLineShare >= max(0.03, minShare) {
                let percent = rawLineShare * 100.0
                let (coldCost, _) = BuildCostCalibration.coldCost(
                    share: workShare,
                    context: context,
                    staticBasis: "compile-density-weighted Swift share",
                    note: "No official prebuilt XCFramework is listed in the offline registry"
                )
                let evidence: JSONValue = .object([
                    ("package", .string(pkg.identity)),
                    ("version", .optional(pkg.version)),
                    ("modules", .integer(pkg.modules)),
                    ("swiftFiles", .integer(pkg.statistics.swiftFiles)),
                    ("swiftLines", .integer(pkg.statistics.swiftLines)),
                    ("share", .fraction(rawLineShare)),
                    ("weightedWorkShare", .fraction(workShare)),
                ])
                findings.append(Finding(
                    id: "\(metadata.id)::\(FindingID.slug(pkg.identity))",
                    rule: metadata.id,
                    severity: .warn,
                    category: .build,
                    tags: metadata.tags,
                    scopeKind: .wholeScheme,
                    fileContext: .project,
                    target: pkg.identity,
                    title: "\(pkg.identity) compiles from source (\(Self.formatPercent(percent)) of Swift lines)",
                    message: "\(pkg.identity) contributes \(Self.formatLines(pkg.statistics.swiftLines)) Swift lines across \(pkg.modules) \(pkg.modules == 1 ? "module" : "modules") (\(Self.formatPercent(percent)) of compiled Swift). No official prebuilt binary is listed in the offline registry.",
                    help: "Prebuild \(pkg.identity) as an internal XCFramework or verify whether upstream publishes a binary artifact (run with --online to check GitHub Releases). \(swiftInterfaceNote)",
                    confidence: .medium,
                    evidence: evidence,
                    cost: FindingCost(cold: coldCost),
                    notScoredReason: "no known official prebuilt binary; requires custom binary packaging or upstream support",
                    fix: FindingFix(
                        kind: "binary-wrapper-package",
                        summary: "Prebuild \(pkg.identity) as an XCFramework or trim unused products from this package.",
                        steps: [
                            "Check whether all imported products from \(pkg.identity) are needed in this scheme.",
                            "Re-run with `--online` to check GitHub Releases for an official XCFramework asset.",
                            "If none exists, archive an internal XCFramework on a release cadence and consume it via `.binaryTarget`.",
                            swiftInterfaceNote,
                        ]
                    ),
                    docs: metadata.docs,
                    locations: manifest.map { [Paths.relativePath($0.directory, to: context.model.root)] } ?? []
                ))
            } else {
                smallNoBinary.append(pkg)
            }
        }

        if !smallNoBinary.isEmpty {
            let groupedLines = smallNoBinary.reduce(0) { $0 + $1.statistics.swiftLines }
            let groupedFiles = smallNoBinary.reduce(0) { $0 + $1.statistics.swiftFiles }
            let groupedShare = Double(groupedLines) / Double(totalLines)
            let groupedWorkShare = smallNoBinary.reduce(0.0) { $0 + (weightedSharesByPackage[$1.identity] ?? 0.0) }
            if groupedShare >= minShare {
                let names = smallNoBinary.map(\.identity)
                let percent = groupedShare * 100.0
                let (coldCost, _) = BuildCostCalibration.coldCost(
                    share: groupedWorkShare > 0 ? groupedWorkShare : groupedShare,
                    context: context,
                    staticBasis: "compile-density-weighted Swift share",
                    note: "Combined share of smaller third-party source packages"
                )
                let evidence: JSONValue = .object([
                    ("packages", .strings(names)),
                    ("packageCount", .integer(names.count)),
                    ("swiftFiles", .integer(groupedFiles)),
                    ("swiftLines", .integer(groupedLines)),
                    ("share", .fraction(groupedShare)),
                ])
                findings.append(Finding(
                    id: "\(metadata.id)::other",
                    rule: metadata.id,
                    severity: .warn,
                    category: .build,
                    tags: metadata.tags,
                    scopeKind: .wholeScheme,
                    fileContext: .project,
                    title: "\(names.count) smaller third-party packages compile from source (\(Self.formatPercent(percent)))",
                    message: "\(names.count) smaller third-party packages (\(names.prefix(5).joined(separator: ", "))\(names.count > 5 ? ", …" : "")) add \(Self.formatLines(groupedLines)) Swift lines (\(Self.formatPercent(percent)) of compiled Swift).",
                    help: "Audit unused third-party dependencies and enable SPM/Xcode compilation caching in CI so small packages are not repeatedly rebuilt.",
                    confidence: .medium,
                    evidence: evidence,
                    cost: FindingCost(cold: coldCost),
                    notScoredReason: "grouped tail of small third-party packages without known prebuilt binaries",
                    fix: FindingFix(
                        kind: "audit-dependencies",
                        summary: "Prune unused third-party packages or cache DerivedData/SourcePackages in CI.",
                        steps: [
                            "Remove packages no longer referenced by targets in this scheme.",
                            "Cache SourcePackages and compilation artifacts across CI runs.",
                        ]
                    ),
                    docs: metadata.docs
                ))
            }
        }

        return RuleOutput(findings: findings)
    }

    private static func relativePath(_ path: String, root: String) -> String {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    private static func formatPercent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    private static func formatLines(_ count: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }
}
