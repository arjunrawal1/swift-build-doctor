import Foundation

/// Flags Debug build settings that slow down local compilation and checks compilation caching parity.
public struct DebugSettingsRule: Rule {
    public let metadata = RuleMetadata(
        id: "build/debug-settings",
        title: "Slow Debug build settings",
        category: .build,
        defaultSeverity: .error,
        tags: ["xcode", "debug", "incremental", "ci"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["change-build-setting"],
        recommendation: "Keep Debug builds incremental, unoptimized (`-Onone`), active-architecture-only (`ONLY_ACTIVE_ARCH = YES`), and free of dSYM/static-analyzer overhead.",
        explanation: "Release-oriented compiler settings in the Debug configuration defeat incremental compilation, multiply codegen time, or generate unused dSYM bundles on every local edit-build-run cycle."
    )

    private struct SettingCheck: Sendable {
        let key: String
        let expected: String
        let baseShare: Double
        let minShare: Double
        let maxShare: Double
        let summary: String
        let isSlow: @Sendable (String) -> Bool
    }

    private static let checks: [SettingCheck] = [
        SettingCheck(
            key: "SWIFT_COMPILATION_MODE",
            expected: "incremental",
            baseShare: 0.14,
            minShare: 0.05,
            maxShare: 0.16,
            summary: "Whole-module optimization in Debug disables per-file incremental Swift builds.",
            isSlow: { $0.lowercased() == "wholemodule" }
        ),
        SettingCheck(
            key: "SWIFT_OPTIMIZATION_LEVEL",
            expected: "-Onone",
            baseShare: 0.16,
            minShare: 0.06,
            maxShare: 0.18,
            summary: "Swift optimization in Debug adds heavy SIL/LLVM optimizer passes on every compile.",
            isSlow: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmed.isEmpty && trimmed != "-Onone"
            }
        ),
        SettingCheck(
            key: "GCC_OPTIMIZATION_LEVEL",
            expected: "0",
            baseShare: 0.05,
            minShare: 0.02,
            maxShare: 0.07,
            summary: "C/Objective-C optimization in Debug slows down Clang compilation.",
            isSlow: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmed.isEmpty && trimmed != "0"
            }
        ),
        SettingCheck(
            key: "ONLY_ACTIVE_ARCH",
            expected: "YES",
            baseShare: 0.18,
            minShare: 0.06,
            maxShare: 0.22,
            summary: "Building all architectures in Debug doubles compilation and linking work.",
            isSlow: { $0.uppercased() == "NO" }
        ),
        SettingCheck(
            key: "DEBUG_INFORMATION_FORMAT",
            expected: "dwarf",
            baseShare: 0.07,
            minShare: 0.03,
            maxShare: 0.09,
            summary: "Generating dSYM bundles in Debug runs dsymutil on every build.",
            isSlow: { $0.lowercased() == "dwarf-with-dsym" }
        ),
        SettingCheck(
            key: "ENABLE_MODULE_VERIFIER",
            expected: "NO",
            baseShare: 0.04,
            minShare: 0.02,
            maxShare: 0.06,
            summary: "Module verifier adds extra Clang verification passes during Debug builds.",
            isSlow: { $0.uppercased() == "YES" }
        ),
        SettingCheck(
            key: "RUN_CLANG_STATIC_ANALYZER",
            expected: "NO",
            baseShare: 0.06,
            minShare: 0.02,
            maxShare: 0.08,
            summary: "Running the Clang Static Analyzer on every Debug build significantly increases C/ObjC build time.",
            isSlow: { $0.uppercased() == "YES" }
        ),
        SettingCheck(
            key: "VALIDATE_PRODUCT",
            expected: "NO",
            baseShare: 0.03,
            minShare: 0.015,
            maxShare: 0.05,
            summary: "App Store product validation is unnecessary during Debug builds.",
            isSlow: { $0.uppercased() == "YES" }
        ),
    ]

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        guard context.summary.scope.configuration.lowercased().contains("debug") else {
            return RuleOutput(findings: [])
        }

        let firstPartyXcodeModules = context.summary.scope.modules
            .compactMap { context.model.modules[$0] }
            .filter { $0.origin.isFirstParty && $0.id.package == nil }
            .sorted { $0.id < $1.id }

        guard !firstPartyXcodeModules.isEmpty || !context.model.projectBuildSettings.isEmpty else {
            return RuleOutput(findings: [])
        }

        let totalFirstPartyLines = max(
            firstPartyXcodeModules.reduce(0) { $0 + (context.summary.swiftLinesByModule[$1.id] ?? 0) },
            1
        )
        let totalLines = max(context.summary.totals.swiftLines, 1)

        var findings = [Finding]()

        for check in Self.checks {
            var affected = [(target: String, value: String, lines: Int)]()
            for module in firstPartyXcodeModules {
                guard let raw = module.buildSettings[check.key] else { continue }
                if check.isSlow(raw) {
                    affected.append((module.id.name, raw, context.summary.swiftLinesByModule[module.id] ?? 0))
                }
            }
            if affected.isEmpty,
               let projectRaw = context.model.projectBuildSettings[check.key],
               check.isSlow(projectRaw)
            {
                affected.append(("project", projectRaw, totalFirstPartyLines))
            }
            guard !affected.isEmpty else { continue }

            let affectedLines = affected.reduce(0) { $0 + $1.lines }
            let weightRatio: Double
            if affectedLines > 0 {
                weightRatio = min(1.0, Double(affectedLines) / Double(totalLines))
            } else {
                weightRatio = Double(affected.count) / Double(max(firstPartyXcodeModules.count, 1))
            }
            let rawShare = check.baseShare * max(weightRatio, 0.35)
            let clampedShare = min(check.maxShare, max(check.minShare, rawShare))

            let targets = affected.map(\.target)
            let observedValues = Array(Set(affected.map(\.value))).sorted()
            let targetDesc = targets.count == 1
                ? "target \(targets[0])"
                : "\(targets.count) targets (\(targets.prefix(4).joined(separator: ", "))\(targets.count > 4 ? ", …" : ""))"

            let (coldCost, coldTaskSeconds) = BuildCostCalibration.coldCost(
                share: clampedShare,
                context: context,
                staticBasis: "build-setting-heuristic",
                note: check.summary
            )

            let evidence: JSONValue = .object([
                ("setting", .string(check.key)),
                ("expected", .string(check.expected)),
                ("observed", .strings(observedValues)),
                ("targets", .strings(targets)),
                ("configuration", .string(context.summary.scope.configuration)),
            ])

            findings.append(Finding(
                id: "\(metadata.id)::\(FindingID.slug(check.key))",
                rule: metadata.id,
                severity: .error,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .project,
                target: targets.count == 1 && targets[0] != "project" ? targets[0] : nil,
                title: "\(check.key) = \(observedValues.joined(separator: ", ")) in \(context.summary.scope.configuration) (\(targetDesc))",
                message: "\(check.key) is set to \(observedValues.joined(separator: ", ")) instead of \(check.expected) on \(targetDesc). \(check.summary)",
                help: "Set \(check.key) = \(check.expected) for the \(context.summary.scope.configuration) configuration.",
                confidence: .high,
                evidence: evidence,
                cost: FindingCost(
                    cold: coldCost,
                    incremental: IncrementalCost(note: check.summary)
                ),
                scoringInput: FindingScoringInput(
                    coldWorkShare: clampedShare,
                    coldSeconds: coldTaskSeconds,
                    position: .parallel,
                    confidenceFactor: Confidence.high.scoreFactor
                ),
                fix: FindingFix(
                    kind: "change-build-setting",
                    summary: "Set \(check.key) = \(check.expected) in the \(context.summary.scope.configuration) configuration.",
                    steps: [
                        "Open your Xcode build settings (or xcconfig / project.yml) for the \(context.summary.scope.configuration) configuration.",
                        "Set `\(check.key) = \(check.expected)` on \(targetDesc).",
                        "Leave Release build settings unchanged.",
                    ]
                ),
                docs: metadata.docs,
                locations: targets.map { "target:\($0) [\(check.key)]" }
            ))
        }

        // Check COMPILATION_CACHE_ENABLE_CACHING opt-in and CI parity.
        let projectCaching = context.model.projectBuildSettings["COMPILATION_CACHE_ENABLE_CACHING"]?.uppercased() == "YES"
        let anyTargetCaching = firstPartyXcodeModules.contains {
            $0.buildSettings["COMPILATION_CACHE_ENABLE_CACHING"]?.uppercased() == "YES"
        }
        let ciCaching = context.model.ciWorkflows.commandLineSettings["COMPILATION_CACHE_ENABLE_CACHING"]?.uppercased() == "YES"
        let matchingCIFiles = ciCaching
            ? (context.model.ciWorkflows.settingFiles["COMPILATION_CACHE_ENABLE_CACHING"] ?? [])
            : []

        if !projectCaching && !anyTargetCaching && !firstPartyXcodeModules.isEmpty {
            let parityNote = ciCaching
                ? "CI workflows already pass COMPILATION_CACHE_ENABLE_CACHING=YES on the command line, but local Xcode Debug builds do not enable it."
                : "Enabling COMPILATION_CACHE_ENABLE_CACHING = YES in Xcode 26+ lets Xcode reuse compiled Swift/Clang artifacts across branch switches and clean builds."
            let evidence: JSONValue = .object([
                ("setting", .string("COMPILATION_CACHE_ENABLE_CACHING")),
                ("expected", .string("YES")),
                ("enabledInProject", .bool(false)),
                ("enabledInCI", .bool(ciCaching)),
                ("ciWorkflowFiles", .strings(matchingCIFiles)),
            ])
            findings.append(Finding(
                id: "\(metadata.id)::compilation-cache-enable-caching",
                rule: metadata.id,
                severity: .warn,
                category: .build,
                tags: metadata.tags,
                scopeKind: .wholeScheme,
                fileContext: .project,
                title: ciCaching
                    ? "COMPILATION_CACHE_ENABLE_CACHING is enabled in CI but not in local Debug settings"
                    : "COMPILATION_CACHE_ENABLE_CACHING is not enabled in Debug settings",
                message: parityNote,
                help: "Set COMPILATION_CACHE_ENABLE_CACHING = YES in your Debug xcconfig or project build settings when building with Xcode 26+.",
                confidence: .medium,
                evidence: evidence,
                notScoredReason: "compilation caching is an opt-in Xcode 26+ feature whose savings depend on cache hit rate",
                fix: FindingFix(
                    kind: "change-build-setting",
                    summary: "Enable COMPILATION_CACHE_ENABLE_CACHING = YES in Debug build settings.",
                    steps: [
                        "Add `COMPILATION_CACHE_ENABLE_CACHING = YES` to your shared Debug build settings or xcconfig.",
                        "Verify Xcode 26+ is used locally and on CI.",
                    ]
                ),
                docs: metadata.docs
            ))
        }

        return RuleOutput(findings: findings)
    }
}
