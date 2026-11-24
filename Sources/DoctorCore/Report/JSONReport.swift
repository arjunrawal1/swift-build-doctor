import Foundation

/// Deterministic, versioned camelCase JSON formatter matching `Schemas/report.schema.json`.
public enum JSONReport {
    public static let schemaVersion = 1

    public static func render(
        _ report: AnalysisReport,
        includeAccepted: Bool = false,
        compact: Bool = false
    ) -> String {
        toJSONValue(report, includeAccepted: includeAccepted).serialized(compact: compact)
    }

    public static func renderError(
        code: String,
        message: String,
        directory: String? = nil,
        elapsedMilliseconds: Int = 0,
        compact: Bool = false
    ) -> String {
        let doc: JSONValue = .object([
            ("schemaVersion", .integer(schemaVersion)),
            ("ok", .bool(false)),
            ("version", .string(SwiftDoctor.version)),
            ("mode", .string("full")),
            ("directory", .optional(directory)),
            ("schemes", .array([])),
            ("diagnostics", .array([])),
            ("summary", .object([
                ("errorCount", .integer(0)),
                ("warningCount", .integer(0)),
                ("affectedFileCount", .integer(0)),
                ("totalDiagnosticCount", .integer(0)),
                ("scoredCount", .integer(0)),
                ("notScoredCount", .integer(0)),
                ("acceptedCount", .integer(0)),
                ("score", .null),
                ("scoreLabel", .null),
                ("byCategory", .object([])),
            ])),
            ("complete", .bool(false)),
            ("skippedChecks", .array([])),
            ("elapsedMilliseconds", .integer(elapsedMilliseconds)),
            ("error", .object([
                ("code", .string(code)),
                ("message", .string(message)),
            ])),
        ])
        return doc.serialized(compact: compact)
    }

    public static func toJSONValue(_ report: AnalysisReport, includeAccepted: Bool = false) -> JSONValue {
        let visibleDiagnostics = includeAccepted
            ? report.diagnostics
            : report.diagnostics.filter { !$0.accepted }

        let byCategoryFields: [(String, JSONValue)] = Pillar.allCases.compactMap { pillar in
            guard let counts = report.summary.byCategory[pillar] else { return nil }
            return (pillar.rawValue, .object([
                ("errors", .integer(counts.errors)),
                ("warnings", .integer(counts.warnings)),
            ]))
        }

        return .object([
            ("schemaVersion", .integer(schemaVersion)),
            ("ok", .bool(true)),
            ("version", .string(SwiftDoctor.version)),
            ("mode", .string(report.mode)),
            ("directory", .string(report.directory)),
            ("schemes", .array(report.schemes.map { schemeJSON($0, includeAccepted: includeAccepted) })),
            ("diagnostics", .array(visibleDiagnostics.map { diagnosticJSON($0, includeScheme: report.schemes.count > 1) })),
            ("summary", .object([
                ("errorCount", .integer(report.summary.errorCount)),
                ("warningCount", .integer(report.summary.warningCount)),
                ("affectedFileCount", .integer(report.summary.affectedFileCount)),
                ("totalDiagnosticCount", .integer(report.summary.totalDiagnosticCount)),
                ("scoredCount", .integer(report.summary.scoredCount)),
                ("notScoredCount", .integer(report.summary.notScoredCount)),
                ("acceptedCount", .integer(report.summary.acceptedCount)),
                ("score", report.summary.score.map(JSONValue.integer) ?? .null),
                ("scoreLabel", report.summary.scoreLabel.map { .string($0.rawValue) } ?? .null),
                ("byCategory", .object(byCategoryFields)),
            ])),
            ("complete", .bool(report.complete)),
            ("skippedChecks", .array(report.skippedChecks.map(skippedJSON))),
            ("elapsedMilliseconds", .integer(report.elapsedMilliseconds)),
            ("error", .null),
        ])
    }

    private static func schemeJSON(_ scheme: SchemeAnalysis, includeAccepted: Bool) -> JSONValue {
        let visible = includeAccepted ? scheme.findings : scheme.activeFindings
        var fields: [(String, JSONValue)] = [
            ("scheme", .string(scheme.scheme)),
            ("configuration", .string(scheme.configuration)),
            ("swiftFileCount", .integer(scheme.summary.uniqueSwiftFiles)),
            ("productionSwiftFileCount", .integer(scheme.summary.productionSwiftFiles)),
            ("swiftLineCount", .integer(scheme.summary.totals.swiftLines)),
            ("moduleCount", .integer(scheme.summary.modules.count)),
            ("buildBasis", .string(scheme.buildBasis.rawValue)),
            ("calibration", calibrationJSON(scheme.calibration)),
            ("score", scheme.score.map(scoreJSON) ?? .null),
        ]
        if let reason = scheme.scoreOmittedReason {
            fields.append(("scoreOmittedReason", .string(reason)))
        }
        fields.append(("complete", .bool(scheme.complete)))
        fields.append(("skippedChecks", .array(scheme.skippedChecks.map(skippedJSON))))
        fields.append(("diagnostics", .array(visible.map { diagnosticJSON($0, includeScheme: false) })))
        return .object(fields)
    }

    private static func calibrationJSON(_ calibration: BuildCalibration) -> JSONValue {
        guard !calibration.isEmpty else { return .null }
        return .object([
            ("coldSeconds", calibration.coldSeconds.map { .decimal($0, places: 1) } ?? .null),
            ("incrementalSeconds", calibration.incrementalSeconds.map { .decimal($0, places: 1) } ?? .null),
            ("taskSeconds", calibration.taskSeconds.map { .decimal($0, places: 1) } ?? .null),
            ("parallelism", calibration.parallelism.map { .decimal($0, places: 1) } ?? .null),
        ])
    }

    private static func scoreJSON(_ score: HealthScore) -> JSONValue {
        let projectedVal: JSONValue
        if let projected = score.projected {
            projectedVal = .object([
                ("value", .integer(projected.value)),
                ("after", .strings(projected.after)),
            ])
        } else {
            projectedVal = .null
        }

        let pillarEntries: [(String, JSONValue)] = Pillar.allCases.compactMap { pillar in
            guard let ps = score.pillars[pillar] else { return nil }
            var fields: [(String, JSONValue)] = [
                ("value", ps.value.map(JSONValue.integer) ?? .null),
                ("weight", .decimal(ps.weight, places: 2)),
                ("applicable", .bool(ps.applicable)),
            ]
            if let basis = ps.basis {
                fields.append(("basis", .string(basis.rawValue)))
            }
            if let cold = ps.cold {
                fields.append(("cold", buildSubScoreJSON(cold)))
            }
            if let inc = ps.incremental {
                fields.append(("incremental", buildSubScoreJSON(inc)))
            }
            return (pillar.rawValue, .object(fields))
        }

        return .object([
            ("value", .integer(score.value)),
            ("label", .string(score.label.rawValue)),
            ("model", .integer(score.model)),
            ("acceptedPoints", .decimal(score.acceptedPoints, places: 1)),
            ("projected", projectedVal),
            ("pillars", .object(pillarEntries)),
            ("warnings", .strings(score.warnings)),
        ])
    }

    private static func buildSubScoreJSON(_ sub: BuildSubScore) -> JSONValue {
        .object([
            ("value", .integer(sub.value)),
            ("referenceSeconds", .decimal(sub.referenceSeconds, places: 1)),
            ("recoverableSeconds", .decimal(sub.recoverableSeconds, places: 1)),
        ])
    }

    public static func diagnosticJSON(_ annotated: AnnotatedFinding, includeScheme: Bool = false) -> JSONValue {
        let f = annotated.finding
        var fields: [(String, JSONValue)] = [
            ("id", .string(f.id)),
            ("fingerprint", .string(f.fingerprint)),
            ("plugin", .string(f.plugin)),
            ("rule", .string(f.rule)),
            ("severity", .string(f.severity.rawValue)),
            ("category", .string(f.category.rawValue)),
            ("tags", .strings(f.tags)),
            ("scopeKind", .string(f.scopeKind.rawValue)),
            ("fileContext", .string(f.fileContext.rawValue)),
            ("filePath", .optional(f.filePath)),
            ("line", f.line.map(JSONValue.integer) ?? .null),
            ("column", f.column.map(JSONValue.integer) ?? .null),
            ("endLine", f.endLine.map(JSONValue.integer) ?? .null),
        ]
        if let target = f.target {
            fields.append(("target", .string(target)))
        }
        if includeScheme {
            fields.append(("scheme", .string(annotated.scheme)))
        }
        fields.append(contentsOf: [
            ("title", .string(f.title)),
            ("message", .string(f.message)),
            ("help", .string(f.help)),
            ("confidence", .string(f.confidence.rawValue)),
        ])
        if let evidence = f.evidence {
            fields.append(("evidence", evidence))
        }
        if let cost = f.cost {
            fields.append(("cost", costJSON(cost)))
        }
        if let impact = f.scoreImpact {
            fields.append(("score", impactJSON(impact, isBuild: f.category == .build)))
        } else {
            fields.append(("score", .null))
            if let reason = f.notScoredReason {
                fields.append(("notScoredReason", .string(reason)))
            }
        }
        fields.append(("fix", .object([
            ("kind", .string(f.fix.kind)),
            ("summary", .string(f.fix.summary)),
            ("steps", .strings(f.fix.steps)),
        ])))
        fields.append(("docs", .string(f.docs)))
        if !f.locations.isEmpty {
            fields.append(("locations", .strings(f.locations)))
        }
        if annotated.accepted {
            fields.append(("accepted", .bool(true)))
            if let reason = annotated.acceptedReason {
                fields.append(("acceptedReason", .string(reason)))
            }
        }
        return .object(fields)
    }

    private static func costJSON(_ cost: FindingCost) -> JSONValue {
        var fields = [(String, JSONValue)]()
        if let cold = cost.cold {
            var coldFields = [(String, JSONValue)]()
            if let share = cold.workShare { coldFields.append(("workShare", .fraction(share))) }
            if let task = cold.taskSeconds { coldFields.append(("taskSeconds", .decimal(task, places: 1))) }
            if let wall = cold.wallSeconds {
                coldFields.append(("wallSeconds", .object([
                    ("low", .decimal(wall.low, places: 1)),
                    ("high", .decimal(wall.high, places: 1)),
                ])))
            }
            if let basis = cold.basis { coldFields.append(("basis", .string(basis))) }
            if let note = cold.note { coldFields.append(("note", .string(note))) }
            fields.append(("cold", .object(coldFields)))
        }
        if let inc = cost.incremental {
            var incFields = [(String, JSONValue)]()
            if let share = inc.workShare { incFields.append(("workShare", .fraction(share))) }
            if let task = inc.taskSeconds { incFields.append(("taskSeconds", .decimal(task, places: 1))) }
            if let down = inc.downstreamShare { incFields.append(("downstreamShare", .fraction(down))) }
            if let note = inc.note { incFields.append(("note", .string(note))) }
            fields.append(("incremental", .object(incFields)))
        }
        return .object(fields)
    }

    private static func impactJSON(_ impact: FindingScoreImpact, isBuild: Bool) -> JSONValue {
        if isBuild {
            var fields: [(String, JSONValue)] = [
                ("pillarPoints", .decimal(impact.pillarPoints, places: 1)),
                ("headlinePoints", .decimal(impact.headlinePoints, places: 1)),
            ]
            if let cold = impact.coldSeconds {
                fields.append(("coldSeconds", .decimal(cold, places: 1)))
            }
            if let inc = impact.incrementalSeconds {
                fields.append(("incrementalSeconds", .decimal(inc, places: 1)))
            }
            if let pos = impact.position {
                fields.append(("position", .string(pos.rawValue)))
            }
            fields.append(("confidenceFactor", .decimal(impact.confidenceFactor, places: 1)))
            return .object(fields)
        }
        return .object([
            ("pillarPenalty", .decimal(impact.pillarPoints, places: 1)),
            ("headlinePoints", .decimal(impact.headlinePoints, places: 1)),
            ("confidenceFactor", .decimal(impact.confidenceFactor, places: 1)),
        ])
    }

    private static func skippedJSON(_ skipped: SkippedCheck) -> JSONValue {
        .object([
            ("rule", .string(skipped.rule)),
            ("reason", .string(skipped.reason)),
        ])
    }
}
