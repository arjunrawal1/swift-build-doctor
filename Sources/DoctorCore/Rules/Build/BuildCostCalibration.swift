import Foundation

/// Shared calibration helper that turns Swift compile work shares into calibrated task-seconds
/// and wall-clock bounds when a build log or `--cold-seconds` is available, using normalized
/// compile-density weights across first-party SwiftUI, first-party non-SwiftUI, and third-party modules.
public enum BuildCostCalibration {
    /// Relative compile-time density per Swift line:
    /// - Non-SwiftUI third-party source packages compile significantly faster per line (~0.4x).
    /// - First-party SwiftUI-heavy modules compile slower per line (~1.9x).
    /// - Ordinary first-party non-SwiftUI modules (and SwiftUI third-party packages) sit at 1.0x.
    public static let thirdPartyNonSwiftUIWeight = 0.4
    public static let firstPartyNonSwiftUIWeight = 1.0
    public static let firstPartySwiftUIWeight = 1.9

    public static func compileDensityWeight(for module: Module, importsSwiftUI: Bool) -> Double {
        if module.origin == .remotePackage {
            return importsSwiftUI ? firstPartyNonSwiftUIWeight : thirdPartyNonSwiftUIWeight
        }
        return importsSwiftUI ? firstPartySwiftUIWeight : firstPartyNonSwiftUIWeight
    }

    /// Computes normalized Swift compile work shares per module in scope so all module shares sum to 1.0.
    public static func normalizedModuleCompileShares(
        model: BuildModel,
        summary: ScopeSummary,
        importsByModule: [ModuleID: Set<String>]? = nil
    ) -> [ModuleID: Double] {
        var weightedByModule = [ModuleID: Double]()
        var totalWeighted = 0.0

        for entry in summary.modules {
            let lines = entry.statistics.swiftLines
            guard lines > 0, let module = model.modules[entry.id] else { continue }
            let usesSwiftUI = moduleImportsSwiftUI(module, precomputed: importsByModule?[entry.id])
            let weight = compileDensityWeight(for: module, importsSwiftUI: usesSwiftUI)
            let weighted = Double(lines) * weight
            weightedByModule[entry.id] = weighted
            totalWeighted += weighted
        }

        guard totalWeighted > 0 else { return [:] }
        return weightedByModule.mapValues { $0 / totalWeighted }
    }

    /// Aggregates normalized compile-density shares per package identity.
    public static func normalizedPackageCompileShares(
        model: BuildModel,
        summary: ScopeSummary,
        importsByModule: [ModuleID: Set<String>]? = nil
    ) -> [String: Double] {
        let byModule = normalizedModuleCompileShares(
            model: model,
            summary: summary,
            importsByModule: importsByModule
        )
        var byPackage = [String: Double]()
        for (modID, share) in byModule {
            if let pkg = modID.package {
                byPackage[pkg, default: 0.0] += share
            }
        }
        return byPackage
    }

    private static func moduleImportsSwiftUI(_ module: Module, precomputed: Set<String>?) -> Bool {
        if let precomputed {
            return precomputed.contains("SwiftUI")
        }
        // Lightweight fallback when called outside full SourceAnalyzer (e.g. standalone rule tests):
        // scan the leading bytes of the module's Swift files for `import SwiftUI`.
        for source in module.sources where source.language == .swift {
            guard let handle = FileHandle(forReadingAtPath: source.path) else { continue }
            let data = handle.readData(ofLength: 1024)
            try? handle.close()
            if !data.isEmpty, let header = String(data: data, encoding: .utf8), header.contains("import SwiftUI") {
                return true
            }
        }
        return false
    }

    static func coldCost(
        share: Double,
        context: RuleContext,
        staticBasis: String,
        note: String?
    ) -> (cost: ColdCost, coldTaskSeconds: Double?) {
        if let swiftTaskSeconds = context.buildLog?.swiftCompileTaskSeconds, swiftTaskSeconds > 0 {
            let taskSecs = share * swiftTaskSeconds
            let parallelism = max(context.calibration.parallelism ?? 1.0, 1.0)
            let highWall = taskSecs / parallelism
            let wall = WallClockRange(low: 0.0, high: highWall)
            return (
                ColdCost(
                    workShare: share,
                    taskSeconds: taskSecs,
                    wallSeconds: wall,
                    basis: "\(staticBasis), calibrated by build log",
                    note: note
                ),
                taskSecs
            )
        }

        // Apply Swift-line compile share to compilation wall time when startup/resolution overhead is separated.
        let referenceCompileWall = context.calibration.compileWallSeconds ?? context.calibration.coldSeconds
        if let compileWall = referenceCompileWall, compileWall > 0 {
            let wall = WallClockRange(low: 0.0, high: share * compileWall * 0.85)
            let basisSuffix = context.calibration.compileWallSeconds != nil
                ? "calibrated by compile wall time"
                : "calibrated by --cold-seconds"
            return (
                ColdCost(
                    workShare: share,
                    wallSeconds: wall,
                    basis: "\(staticBasis), \(basisSuffix)",
                    note: note
                ),
                nil
            )
        }

        return (
            ColdCost(
                workShare: share,
                basis: staticBasis,
                note: note
            ),
            nil
        )
    }
}
