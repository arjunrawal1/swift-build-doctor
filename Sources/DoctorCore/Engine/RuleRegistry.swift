import Foundation

/// Central catalog of diagnostic rules across all six pillars.
/// Future milestones (M3 log rules, M4 SwiftSyntax AST rules) register directly here
/// without changing the engine, scorer, config loader, or report formatters.
public struct RuleRegistry: Sendable {
    public let rules: [any Rule]
    private let byID: [String: any Rule]
    private let byShortName: [String: [any Rule]]

    public init(rules: [any Rule]) {
        let sorted = rules.sorted { lhs, rhs in
            if lhs.metadata.category != rhs.metadata.category {
                return lhs.metadata.category < rhs.metadata.category
            }
            return lhs.metadata.id < rhs.metadata.id
        }
        self.rules = sorted
        var idMap = [String: any Rule]()
        var shortMap = [String: [any Rule]]()
        for rule in sorted {
            idMap[rule.metadata.id] = rule
            if let short = rule.metadata.id.split(separator: "/", maxSplits: 1).last {
                shortMap[String(short), default: []].append(rule)
            }
        }
        self.byID = idMap
        self.byShortName = shortMap
    }

    /// The default built-in rule set for the current version of `swift-doctor`.
    public static let `default` = RuleRegistry(rules: [
        // Pillar 1: Build (11 rules: 9 static + 2 log-calibrated)
        ThirdPartySourceRule(),
        AlwaysRunScriptRule(),
        DebugSettingsRule(),
        DuplicateCompilationRule(),
        MacroToolchainRule(),
        GeneratedCodeRule(),
        OversizedModuleRule(),
        RebuildFanoutRule(),
        DependencyChainRule(),
        SlowTypeCheckRule(),
        FixedOverheadRule(),

        // Pillar 2: Performance (12 rules)
        ScrollViewEagerListRule(),
        ForEachNonConstantViewsRule(),
        AnyViewTypeErasureRule(),
        ExpensiveAllocInBodyRule(),
        GeometryReaderOveruseRule(),
        MainThreadSyncIORule(),
        LegacyImageContextRule(),
        ExcessiveDynamicFrameworksRule(),
        UnthinnedLooseAssetsRule(),
        ReleaseSizeSettingsRule(),
        InefficientCollectionChainRule(),
        AwaitInLoopRule(),

        // Pillar 3: Correctness (11 rules)
        ObservedObjectInlineInitRule(),
        ForEachUnstableIDRule(),
        StateMutationInBodyRule(),
        OnAppearUnmanagedTaskRule(),
        BlockingCooperativeThreadRule(),
        UncheckedSendableMutableStateRule(),
        ActorReentrancyStaleCheckRule(),
        UnmanagedObserverTeardownRule(),
        StrongSelfEscapingCycleRule(),
        TaskDetachedWithoutReasonRule(),
        ForceUnwrapProductionRule(),

        // Pillar 4: Architecture (6 rules)
        UnusedDependencyRule(),
        OrphanedSourceFileRule(),
        ExportedImportRule(),
        GiantViewOrFunctionRule(),
        GlobalMutableStateRule(),
        DeprecatedAppleAPIRule(),

        // Pillar 5: Security (8 rules)
        HardcodedSecretRule(),
        SensitiveDataInUserDefaultsRule(),
        WeakKeychainAccessibilityRule(),
        ATSArbitraryLoadsRule(),
        InsecureCryptoRule(),
        SQLStringInterpolationRule(),
        UnsafeWebViewOrTLSRule(),
        MissingPrivacyManifestRule(),

        // Pillar 6: Accessibility (6 rules)
        IconButtonMissingLabelRule(),
        ImageMissingAccessibilityRule(),
        TapGestureInsteadOfButtonRule(),
        FixedFontSizeRule(),
        HiddenInteractiveControlRule(),
        UnreducedRepeatingMotionRule(),
    ])

    /// Resolves a qualified (`build/third-party-source`) or unambiguous short (`third-party-source`) rule ID.
    public func resolveRuleID(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = byID[trimmed] {
            return exact.metadata.id
        }
        if let matches = byShortName[trimmed], matches.count == 1 {
            return matches[0].metadata.id
        }
        return nil
    }

    public func rule(matching input: String) -> (any Rule)? {
        guard let id = resolveRuleID(input) else { return nil }
        return byID[id]
    }

    /// Returns rules filtered by optional pillar and/or domain tag.
    public func filtered(category: Pillar? = nil, tag: String? = nil) -> [any Rule] {
        rules.filter { rule in
            if let category, rule.metadata.category != category {
                return false
            }
            if let tag {
                let needle = tag.lowercased()
                if !rule.metadata.tags.contains(where: { $0.lowercased() == needle }) {
                    return false
                }
            }
            return true
        }
    }

    /// Distinct pillars that currently have at least one registered rule.
    public var registeredPillars: [Pillar] {
        Pillar.allCases.filter { pillar in
            rules.contains { $0.metadata.category == pillar }
        }
    }
}
