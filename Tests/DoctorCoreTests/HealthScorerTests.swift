import Foundation
import Testing
@testable import DoctorCore

@Suite struct HealthScorerTests {
    private func makeBuildFinding(
        id: String,
        share: Double,
        confidence: Confidence = .high,
        coldSeconds: Double? = nil,
        incrementalSeconds: Double? = nil,
        position: WorkPosition = .parallel
    ) -> Finding {
        Finding(
            id: id,
            rule: "build/third-party-source",
            severity: .error,
            category: .build,
            tags: ["spm"],
            scopeKind: .wholeScheme,
            fileContext: .project,
            title: "Build finding \(id)",
            message: "msg",
            help: "help",
            confidence: confidence,
            scoringInput: FindingScoringInput(
                coldWorkShare: share,
                coldSeconds: coldSeconds,
                incrementalSeconds: incrementalSeconds,
                position: position,
                confidenceFactor: confidence.scoreFactor
            ),
            fix: FindingFix(kind: "replace-package-url", summary: "Fix \(id)")
        )
    }

    private func makeCodeQualityFinding(
        id: String,
        rule: String,
        pillar: Pillar,
        severity: Severity = .error,
        confidence: Confidence = .high,
        fileContext: FileContext = .production
    ) -> Finding {
        Finding(
            id: id,
            rule: rule,
            severity: severity,
            category: pillar,
            tags: ["swiftui"],
            scopeKind: .fileLevel,
            fileContext: fileContext,
            filePath: "Sources/File.swift",
            line: 10,
            title: "Issue \(id)",
            message: "msg",
            help: "help",
            confidence: confidence,
            fix: FindingFix(kind: "refactor", summary: "Refactor")
        )
    }

    @Test func buildStaticNormalizesToFullWeightAndProjectsTop3() {
        let findings = [
            makeBuildFinding(id: "build/third-party-source::a", share: 0.20, confidence: .high),
            makeBuildFinding(id: "build/third-party-source::b", share: 0.15, confidence: .high),
            makeBuildFinding(id: "build/macro-toolchain::swift-syntax", share: 0.20, confidence: .medium), // 0.10 effective
            makeBuildFinding(id: "build/duplicate-compilation::x", share: 0.05, confidence: .high),
        ]

        let result = HealthScorer.score(
            findings: findings,
            input: HealthScorer.Input(
                activePillars: [.build],
                basis: .static,
                calibration: BuildCalibration(coldSeconds: 200),
                productionSwiftFiles: 100
            )
        )

        // Total effective share = 0.20 + 0.15 + 0.10 + 0.05 = 0.50 -> score = 50 (Poor)
        #expect(result.score.value == 50)
        #expect(result.score.label == .poor)
        #expect(result.score.pillars[.build]?.weight == 1.0)
        #expect(result.score.pillars[.build]?.value == 50)
        #expect(result.score.pillars[.build]?.cold?.recoverableSeconds == 100.0)

        // Top 3 fixes remove 0.20 + 0.15 + 0.10 = 0.45 -> projected = 95!
        #expect(result.score.projected?.value == 95)
        #expect(result.score.projected?.after.count == 3)
    }

    @Test func buildMeasuredUsesSerialVsParallelAndWarnsOnLowParallelism() {
        let findings = [
            makeBuildFinding(id: "build/fixed-overhead::spm", share: 0, coldSeconds: 20, incrementalSeconds: 10, position: .serial),
            makeBuildFinding(id: "build/third-party-source::lottie", share: 0, coldSeconds: 40, incrementalSeconds: 0, position: .parallel),
        ]

        let result = HealthScorer.score(
            findings: findings,
            input: HealthScorer.Input(
                activePillars: [.build],
                basis: .measured,
                calibration: BuildCalibration(coldSeconds: 100, incrementalSeconds: 40, taskSeconds: 200, parallelism: 2.0),
                productionSwiftFiles: 50,
                coreCount: 8
            )
        )

        // Cold recoverable = 20 (serial) + 40 / 2.0 (parallel) = 40s / 100s -> cold score 60
        // Incremental recoverable = 10s / 40s -> inc score 75
        // Mean = (60 + 75) / 2 = 67.5 -> 68
        #expect(result.score.value == 68)
        #expect(result.score.pillars[.build]?.cold?.value == 60)
        #expect(result.score.pillars[.build]?.incremental?.value == 75)
        #expect(result.score.warnings.count == 1)
    }

    @Test func acceptedFindingsStayInScoreAndReportAcceptedPoints() {
        let f1 = makeBuildFinding(id: "build/third-party-source::a", share: 0.20)
        let f2 = makeBuildFinding(id: "build/third-party-source::b", share: 0.10)

        let result = HealthScorer.score(
            findings: [f1, f2],
            input: HealthScorer.Input(
                activePillars: [.build],
                productionSwiftFiles: 50,
                acceptedFindingIDs: [f1.id]
            )
        )

        // Score still reflects BOTH findings (70), acceptedPoints = 20.0, projection only removes f2 -> 80.
        #expect(result.score.value == 70)
        #expect(result.score.label == .fair)
        #expect(result.score.acceptedPoints == 20.0)
        #expect(result.score.projected?.after == [f2.id])
        #expect(result.score.projected?.value == 80)
    }

    @Test func multiPillarCodeQualityFormulaAndNotApplicableReNormalization() {
        let findings = [
            makeCodeQualityFinding(id: "p1", rule: "performance/main-thread-sync-io", pillar: .performance, severity: .error),
            makeCodeQualityFinding(id: "p2", rule: "performance/main-thread-sync-io", pillar: .performance, severity: .error),
            // Test context finding must NOT affect code-quality score!
            makeCodeQualityFinding(id: "t1", rule: "security/hardcoded-secret", pillar: .security, severity: .error, fileContext: .test),
        ]

        // 5 active applicable pillars (Accessibility marked notApplicable -> remaining weights sum to 0.90).
        let result = HealthScorer.score(
            findings: findings,
            input: HealthScorer.Input(
                activePillars: Pillar.allCases,
                applicablePillars: [.build, .performance, .correctness, .architecture, .security],
                productionSwiftFiles: 40 // S_eff = 40, denom = 2.0
            )
        )

        // Performance penalty: min(18, 6 * 1.0 * (1 + ln(1 + 2 / 2))) = 6 * (1 + ln(2)) ≈ 10.1589 -> pillar score 90
        #expect(result.score.pillars[.performance]?.value == 90)
        // Security has only test finding -> remains 100
        #expect(result.score.pillars[.security]?.value == 100)
        // Accessibility is notApplicable with weight 0
        #expect(result.score.pillars[.accessibility]?.applicable == false)
        #expect(result.score.pillars[.accessibility]?.weight == 0.0)
        // Re-normalized weights sum to 1.0
        let weightSum = Pillar.allCases.reduce(0.0) { $0 + (result.score.pillars[$1]?.weight ?? 0.0) }
        #expect(abs(weightSum - 1.0) < 0.0001)
        #expect(result.score.label == .good)
    }

    @Test func scoreBandsCoverAllBoundaries() {
        #expect(ScoreLabel.from(score: 100) == .good)
        #expect(ScoreLabel.from(score: 90) == .good)
        #expect(ScoreLabel.from(score: 89) == .fair)
        #expect(ScoreLabel.from(score: 70) == .fair)
        #expect(ScoreLabel.from(score: 69) == .poor)
        #expect(ScoreLabel.from(score: 0) == .poor)
    }
}
