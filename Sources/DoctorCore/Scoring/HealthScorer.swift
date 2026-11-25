import Foundation

/// Score band labels defined by the spec (`90–100` Good, `70–89` Fair, `0–69` Poor).
public enum ScoreLabel: String, Sendable, Equatable {
    case good = "Good"
    case fair = "Fair"
    case poor = "Poor"

    public static func from(score: Int) -> ScoreLabel {
        if score >= 90 { return .good }
        if score >= 70 { return .fair }
        return .poor
    }
}

/// Measured cold or incremental sub-score component for the Build pillar.
public struct BuildSubScore: Sendable, Equatable {
    public let value: Int
    public let referenceSeconds: Double
    public let recoverableSeconds: Double

    public init(value: Int, referenceSeconds: Double, recoverableSeconds: Double) {
        self.value = value
        self.referenceSeconds = referenceSeconds
        self.recoverableSeconds = recoverableSeconds
    }
}

/// Sub-score and weight breakdown for one pillar.
public struct PillarScore: Sendable, Equatable {
    public let pillar: Pillar
    public let value: Int?
    public let weight: Double
    public let applicable: Bool
    public let basis: BuildBasis?
    public let cold: BuildSubScore?
    public let incremental: BuildSubScore?

    public init(
        pillar: Pillar,
        value: Int?,
        weight: Double,
        applicable: Bool,
        basis: BuildBasis? = nil,
        cold: BuildSubScore? = nil,
        incremental: BuildSubScore? = nil
    ) {
        self.pillar = pillar
        self.value = value
        self.weight = weight
        self.applicable = applicable
        self.basis = basis
        self.cold = cold
        self.incremental = incremental
    }
}

/// Recomputed headline score if the top 3 scored fixes are applied.
public struct ProjectedScore: Sendable, Equatable {
    public let value: Int
    public let after: [String]

    public init(value: Int, after: [String]) {
        self.value = value
        self.after = after
    }
}

/// Complete local 0–100 health score for one scheme.
public struct HealthScore: Sendable, Equatable {
    public static let currentModelVersion = 1

    public let value: Int
    public let label: ScoreLabel
    public let model: Int
    public let acceptedPoints: Double
    public let projected: ProjectedScore?
    public let pillars: [Pillar: PillarScore]
    public let warnings: [String]

    public init(
        value: Int,
        label: ScoreLabel,
        model: Int = HealthScore.currentModelVersion,
        acceptedPoints: Double,
        projected: ProjectedScore?,
        pillars: [Pillar: PillarScore],
        warnings: [String] = []
    ) {
        self.value = value
        self.label = label
        self.model = model
        self.acceptedPoints = acceptedPoints
        self.projected = projected
        self.pillars = pillars
        self.warnings = warnings
    }
}

/// Pure, local, deterministic 0–100 scorer implementing the unified 6-pillar spec formula.
public enum HealthScorer {
    public struct Input: Sendable {
        public let activePillars: [Pillar]
        public let applicablePillars: Set<Pillar>
        public let basis: BuildBasis
        public let calibration: BuildCalibration
        public let productionSwiftFiles: Int
        public let acceptedFindingIDs: Set<String>
        public let scoredFileContexts: Set<FileContext>
        public let coreCount: Int
        public let extraWarnings: [String]

        public init(
            activePillars: [Pillar],
            applicablePillars: Set<Pillar>? = nil,
            basis: BuildBasis = .static,
            calibration: BuildCalibration = BuildCalibration(),
            productionSwiftFiles: Int,
            acceptedFindingIDs: Set<String> = [],
            scoredFileContexts: Set<FileContext> = [.production, .project],
            coreCount: Int = ProcessInfo.processInfo.processorCount,
            extraWarnings: [String] = []
        ) {
            self.activePillars = activePillars
            self.applicablePillars = applicablePillars ?? Set(activePillars)
            self.basis = basis
            self.calibration = calibration
            self.productionSwiftFiles = productionSwiftFiles
            self.acceptedFindingIDs = acceptedFindingIDs
            self.scoredFileContexts = scoredFileContexts
            self.coreCount = max(coreCount, 1)
            self.extraWarnings = extraWarnings
        }
    }

    public struct Result: Sendable {
        public let score: HealthScore
        public let findings: [Finding]
    }

    /// Computes pillar sub-scores, attaches per-finding `scoreImpact`, calculates `acceptedPoints`,
    /// and projects the score after the top 3 active (non-accepted) scored fixes.
    public static func score(findings: [Finding], input: Input) -> Result {
        let normalizedWeights = computeNormalizedWeights(
            active: input.activePillars,
            applicable: input.applicablePillars
        )

        var annotated = findings
        let eval = evaluate(findings: &annotated, input: input, normalizedWeights: normalizedWeights, attachImpacts: true)

        // Compute acceptedPoints: how many headline points are held by accepted/ignored findings.
        let acceptedPoints: Double
        if input.acceptedFindingIDs.isEmpty {
            acceptedPoints = 0.0
        } else {
            var withoutAccepted = findings.filter { !input.acceptedFindingIDs.contains($0.id) }
            let withoutEval = evaluate(findings: &withoutAccepted, input: input, normalizedWeights: normalizedWeights, attachImpacts: false)
            acceptedPoints = max(0.0, roundToTenth(withoutEval.exactHeadline - eval.exactHeadline))
        }

        // Compute top-3 fix projection using only non-accepted scored findings.
        let projected = computeProjection(
            allFindings: findings,
            annotated: annotated,
            currentHeadline: eval.headline,
            input: input,
            normalizedWeights: normalizedWeights
        )

        let healthScore = HealthScore(
            value: eval.headline,
            label: ScoreLabel.from(score: eval.headline),
            model: HealthScore.currentModelVersion,
            acceptedPoints: acceptedPoints,
            projected: projected,
            pillars: eval.pillarScores,
            warnings: eval.warnings + input.extraWarnings
        )

        return Result(score: healthScore, findings: annotated)
    }

    private struct Evaluation {
        let headline: Int
        let exactHeadline: Double
        let pillarScores: [Pillar: PillarScore]
        let warnings: [String]
    }

    private static func computeNormalizedWeights(active: [Pillar], applicable: Set<Pillar>) -> [Pillar: Double] {
        let eligible = active.filter { applicable.contains($0) }
        let total = eligible.reduce(0.0) { $0 + $1.defaultWeight }
        guard total > 0 else { return [:] }
        var result = [Pillar: Double]()
        for pillar in eligible {
            result[pillar] = pillar.defaultWeight / total
        }
        return result
    }

    private static func evaluate(
        findings: inout [Finding],
        input: Input,
        normalizedWeights: [Pillar: Double],
        attachImpacts: Bool
    ) -> Evaluation {
        var pillarScores = [Pillar: PillarScore]()
        var warnings = [String]()
        var weightedSum = 0.0

        for pillar in input.activePillars {
            let applicable = input.applicablePillars.contains(pillar)
            let weight = normalizedWeights[pillar] ?? 0.0
            if !applicable {
                pillarScores[pillar] = PillarScore(
                    pillar: pillar,
                    value: nil,
                    weight: 0.0,
                    applicable: false,
                    basis: pillar == .build ? input.basis : nil
                )
                continue
            }

            if pillar.usesBuildScoreModel {
                let buildResult = evaluateBuildPillar(
                    findings: &findings,
                    weight: weight,
                    input: input,
                    attachImpacts: attachImpacts
                )
                pillarScores[pillar] = buildResult.pillarScore
                warnings.append(contentsOf: buildResult.warnings)
                weightedSum += weight * buildResult.exactScore
            } else {
                let cqResult = evaluateCodeQualityPillar(
                    pillar: pillar,
                    findings: &findings,
                    weight: weight,
                    productionSwiftFiles: input.productionSwiftFiles,
                    scoredFileContexts: input.scoredFileContexts,
                    attachImpacts: attachImpacts
                )
                pillarScores[pillar] = cqResult.pillarScore
                weightedSum += weight * cqResult.exactScore
            }
        }

        let exactHeadline = clamp(weightedSum, min: 0.0, max: 100.0)
        let headline = Int(exactHeadline.rounded())
        return Evaluation(
            headline: headline,
            exactHeadline: exactHeadline,
            pillarScores: pillarScores,
            warnings: warnings
        )
    }

    private static func evaluateBuildPillar(
        findings: inout [Finding],
        weight: Double,
        input: Input,
        attachImpacts: Bool
    ) -> (pillarScore: PillarScore, exactScore: Double, warnings: [String]) {
        var warnings = [String]()
        if let parallelism = input.calibration.parallelism,
           parallelism > 0,
           parallelism < Double(input.coreCount) / 2.0
        {
            warnings.append(
                "Measured build parallelism (\(String(format: "%.1f", parallelism))×) is below half of available cores (\(input.coreCount)); wall-clock savings may be conservative."
            )
        }

        let buildIndices = findings.indices.filter {
            findings[$0].category == .build && findings[$0].scoringInput != nil
        }

        // Measured or log mode with reference wall-clock times.
        let hasColdRef = (input.basis != .static) && ((input.calibration.coldSeconds ?? 0) > 0)
        let hasIncRef = (input.basis != .static) && ((input.calibration.incrementalSeconds ?? 0) > 0)

        if hasColdRef || hasIncRef {
            let coldRef = input.calibration.coldSeconds ?? 0
            let compileWallRef = input.calibration.compileWallSeconds ?? coldRef
            let incRef = input.calibration.incrementalSeconds ?? 0
            let parallelism = max(input.calibration.parallelism ?? 1.0, 1.0)

            var totalRecoverableCold = 0.0
            var totalRecoverableInc = 0.0
            var perFindingCold = [Int: Double]()
            var perFindingInc = [Int: Double]()

            for idx in buildIndices {
                guard let si = findings[idx].scoringInput else { continue }
                var recCold = 0.0
                if hasColdRef {
                    if let secs = si.coldSeconds {
                        let effective = si.position == .serial ? secs : (secs / parallelism)
                        recCold = max(0.0, effective * si.confidenceFactor)
                    } else if si.coldWorkShare > 0 {
                        // Apply compile work share to compilation wall time rather than total wall time when separated.
                        recCold = max(0.0, compileWallRef * si.coldWorkShare * si.confidenceFactor)
                    }
                    if let highBound = findings[idx].cost?.cold?.wallSeconds?.high, highBound > 0 {
                        recCold = min(recCold, highBound)
                    }
                }
                var recInc = 0.0
                if hasIncRef, let secs = si.incrementalSeconds {
                    recInc = max(0.0, secs * si.confidenceFactor)
                }
                perFindingCold[idx] = recCold
                perFindingInc[idx] = recInc
                totalRecoverableCold += recCold
                totalRecoverableInc += recInc
            }

            let coldScoreExact: Double? = hasColdRef
                ? clamp(100.0 * (1.0 - min(totalRecoverableCold / coldRef, 1.0)), min: 0.0, max: 100.0)
                : nil
            let incScoreExact: Double? = hasIncRef
                ? clamp(100.0 * (1.0 - min(totalRecoverableInc / incRef, 1.0)), min: 0.0, max: 100.0)
                : nil

            let subCount = (coldScoreExact != nil ? 1.0 : 0.0) + (incScoreExact != nil ? 1.0 : 0.0)
            let exactBuild = ((coldScoreExact ?? 0.0) + (incScoreExact ?? 0.0)) / max(subCount, 1.0)

            if attachImpacts {
                let coldScale = hasColdRef && totalRecoverableCold > coldRef ? (coldRef / totalRecoverableCold) : 1.0
                let incScale = hasIncRef && totalRecoverableInc > incRef ? (incRef / totalRecoverableInc) : 1.0
                for idx in buildIndices {
                    guard let si = findings[idx].scoringInput else { continue }
                    let cSec = perFindingCold[idx] ?? 0.0
                    let iSec = perFindingInc[idx] ?? 0.0
                    let cPts = hasColdRef ? (100.0 * (cSec * coldScale) / coldRef) : 0.0
                    let iPts = hasIncRef ? (100.0 * (iSec * incScale) / incRef) : 0.0
                    let pillarPts = (cPts + iPts) / max(subCount, 1.0)
                    let headlinePts = pillarPts * weight
                    findings[idx].scoreImpact = FindingScoreImpact(
                        pillarPoints: pillarPts,
                        headlinePoints: headlinePts,
                        coldSeconds: hasColdRef ? roundToTenth(cSec) : nil,
                        incrementalSeconds: hasIncRef ? roundToTenth(iSec) : nil,
                        position: si.position,
                        confidenceFactor: si.confidenceFactor
                    )
                }
            }

            let coldSub = coldScoreExact.map {
                BuildSubScore(
                    value: Int($0.rounded()),
                    referenceSeconds: roundToTenth(coldRef),
                    recoverableSeconds: roundToTenth(totalRecoverableCold)
                )
            }
            let incSub = incScoreExact.map {
                BuildSubScore(
                    value: Int($0.rounded()),
                    referenceSeconds: roundToTenth(incRef),
                    recoverableSeconds: roundToTenth(totalRecoverableInc)
                )
            }

            let pillarScore = PillarScore(
                pillar: .build,
                value: Int(exactBuild.rounded()),
                weight: weight,
                applicable: true,
                basis: input.basis,
                cold: coldSub,
                incremental: incSub
            )
            return (pillarScore, exactBuild, warnings)
        }

        // Static basis: build_score = 100 * (1 - recoverable_compile_share).
        var rawWeightedShares = [Int: Double]()
        var totalShare = 0.0
        for idx in buildIndices {
            guard let si = findings[idx].scoringInput else { continue }
            let effectiveShare = max(0.0, si.coldWorkShare) * si.confidenceFactor
            rawWeightedShares[idx] = effectiveShare
            totalShare += effectiveShare
        }

        let clampedTotal = min(totalShare, 1.0)
        let exactBuild = clamp(100.0 * (1.0 - clampedTotal), min: 0.0, max: 100.0)
        let scale = totalShare > 1.0 ? (1.0 / totalShare) : 1.0
        let optionalCold = input.calibration.compileWallSeconds ?? input.calibration.coldSeconds

        if attachImpacts {
            for idx in buildIndices {
                guard let si = findings[idx].scoringInput else { continue }
                let share = rawWeightedShares[idx] ?? 0.0
                let pillarPts = 100.0 * share * scale
                let headlinePts = pillarPts * weight
                let estColdSeconds: Double? = optionalCold.map { cold in
                    var raw = cold * share
                    if let highBound = findings[idx].cost?.cold?.wallSeconds?.high, highBound > 0 {
                        raw = min(raw, highBound)
                    }
                    return roundToTenth(raw)
                }
                findings[idx].scoreImpact = FindingScoreImpact(
                    pillarPoints: pillarPts,
                    headlinePoints: headlinePts,
                    coldSeconds: estColdSeconds,
                    incrementalSeconds: nil,
                    position: si.position,
                    confidenceFactor: si.confidenceFactor
                )
            }
        }

        let coldSub: BuildSubScore? = optionalCold.flatMap { ref in
            guard ref > 0 else { return nil }
            return BuildSubScore(
                value: Int(exactBuild.rounded()),
                referenceSeconds: roundToTenth(ref),
                recoverableSeconds: roundToTenth(ref * clampedTotal)
            )
        }

        let pillarScore = PillarScore(
            pillar: .build,
            value: Int(exactBuild.rounded()),
            weight: weight,
            applicable: true,
            basis: input.basis,
            cold: coldSub,
            incremental: nil
        )
        return (pillarScore, exactBuild, warnings)
    }

    /// Size-normalized diminishing-returns penalty model for the five code-quality pillars:
    /// `rule_penalty(r) = min(cap_r, weight_r * c_r * (1 + ln(1 + n / (S_eff / 20))))`
    private static func evaluateCodeQualityPillar(
        pillar: Pillar,
        findings: inout [Finding],
        weight: Double,
        productionSwiftFiles: Int,
        scoredFileContexts: Set<FileContext>,
        attachImpacts: Bool
    ) -> (pillarScore: PillarScore, exactScore: Double) {
        let sEff = max(Double(productionSwiftFiles), 20.0)
        let denom = sEff / 20.0

        // Group eligible scored findings by rule ID.
        var indicesByRule = [String: [Int]]()
        for idx in findings.indices {
            let f = findings[idx]
            guard f.category == pillar else { continue }
            guard f.notScoredReason == nil else { continue }
            guard f.confidence.scoreFactor > 0 else { continue }
            // Exclude non-production file contexts (test, preview, generated) unless configured via surfaces.
            if f.scopeKind == .fileLevel && !scoredFileContexts.contains(f.fileContext) {
                continue
            }
            indicesByRule[f.rule, default: []].append(idx)
        }

        var totalPenalty = 0.0
        for (_, indices) in indicesByRule.sorted(by: { $0.key < $1.key }) {
            guard let firstIdx = indices.first else { continue }
            let severity = findings[firstIdx].severity
            let ruleWeight = severity == .error ? 6.0 : 2.5
            let ruleCap = severity == .error ? 18.0 : 9.0
            let confidenceFactor = findings[firstIdx].confidence.scoreFactor
            let n = Double(indices.count)

            let penalty = min(ruleCap, ruleWeight * confidenceFactor * (1.0 + log(1.0 + n / denom)))
            totalPenalty += penalty

            if attachImpacts {
                let perFindingPillar = penalty / n
                let perFindingHeadline = perFindingPillar * weight
                for idx in indices {
                    findings[idx].scoreImpact = FindingScoreImpact(
                        pillarPoints: perFindingPillar,
                        headlinePoints: perFindingHeadline,
                        coldSeconds: nil,
                        incrementalSeconds: nil,
                        position: nil,
                        confidenceFactor: confidenceFactor
                    )
                }
            }
        }

        let exactScore = clamp(100.0 - totalPenalty, min: 0.0, max: 100.0)
        let pillarScore = PillarScore(
            pillar: pillar,
            value: Int(exactScore.rounded()),
            weight: weight,
            applicable: true
        )
        return (pillarScore, exactScore)
    }

    private static func computeProjection(
        allFindings: [Finding],
        annotated: [Finding],
        currentHeadline: Int,
        input: Input,
        normalizedWeights: [Pillar: Double]
    ) -> ProjectedScore? {
        // Rank fix units (individual Build findings, or rule groups for file-level code-quality findings)
        // by their headline point impact, excluding accepted findings.
        struct FixUnit {
            let key: String
            let label: String
            let headlinePoints: Double
            let findingIDs: Set<String>
        }

        var units = [FixUnit]()
        var cqByRule = [String: (points: Double, ids: Set<String>)]()

        for finding in annotated {
            guard !input.acceptedFindingIDs.contains(finding.id) else { continue }
            guard let impact = finding.scoreImpact, impact.headlinePoints > 0 else { continue }
            if finding.category == .build || finding.scopeKind == .wholeScheme {
                units.append(FixUnit(
                    key: finding.id,
                    label: finding.id,
                    headlinePoints: impact.headlinePoints,
                    findingIDs: [finding.id]
                ))
            } else {
                var entry = cqByRule[finding.rule] ?? (0.0, [])
                entry.points += impact.headlinePoints
                entry.ids.insert(finding.id)
                cqByRule[finding.rule] = entry
            }
        }

        for (ruleID, entry) in cqByRule {
            units.append(FixUnit(
                key: ruleID,
                label: ruleID,
                headlinePoints: entry.points,
                findingIDs: entry.ids
            ))
        }

        units.sort { lhs, rhs in
            if lhs.headlinePoints != rhs.headlinePoints {
                return lhs.headlinePoints > rhs.headlinePoints
            }
            return lhs.key < rhs.key
        }

        let topThree = Array(units.prefix(3))
        guard !topThree.isEmpty else { return nil }

        let removedIDs = topThree.reduce(into: Set<String>()) { $0.formUnion($1.findingIDs) }
        var remaining = allFindings.filter { !removedIDs.contains($0.id) }
        let projectedEval = evaluate(findings: &remaining, input: input, normalizedWeights: normalizedWeights, attachImpacts: false)
        guard projectedEval.headline > currentHeadline else { return nil }

        return ProjectedScore(
            value: projectedEval.headline,
            after: topThree.map(\.label)
        )
    }

    private static func clamp(_ value: Double, min lo: Double, max hi: Double) -> Double {
        Swift.min(hi, Swift.max(lo, value))
    }

    private static func roundToTenth(_ value: Double) -> Double {
        (value * 10.0).rounded() / 10.0
    }
}
