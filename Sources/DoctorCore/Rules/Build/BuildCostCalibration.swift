import Foundation

/// Shared calibration helper that turns a Swift compile work share into calibrated task-seconds,
/// wall-clock bounds, and `FindingScoringInput` when a build log or `--cold-seconds` is available.
enum BuildCostCalibration {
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
            let wall = WallClockRange(low: share * compileWall * 0.4, high: share * compileWall * 0.85)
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
