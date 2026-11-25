import Foundation

// MARK: - 8. performance/excessive-dynamic-frameworks

public struct ExcessiveDynamicFrameworksRule: Rule {
    public let metadata = RuleMetadata(
        id: "performance/excessive-dynamic-frameworks",
        title: "App embeds excessive app-only dynamic frameworks",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["launch"],
        needs: [.projectModel],
        scopeSupport: .wholeScheme,
        confidence: .medium,
        scored: true,
        fixKinds: ["link-statically"],
        recommendation: "Link app-only frameworks statically and reserve dynamic frameworks for code shared with app extensions.",
        explanation: "Embedding more than a handful of non-system dynamic frameworks increases dyld pre-main launch work on every cold app start. Frameworks that are not shared with app extensions should generally be linked statically."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let maxAllowed = context.config.thresholds.maxDynamicFrameworks
        let model = context.model

        // Collect all modules depended on by any app extension target in the repository.
        var extensionSharedModules = Set<ModuleID>()
        var extensionSharedNames = Set<String>()
        for module in model.modules.values where module.kind == .appExtension {
            var queue = module.dependencies.map(\.module)
            var visited = Set<ModuleID>()
            while let current = queue.popLast() {
                guard visited.insert(current).inserted else { continue }
                extensionSharedModules.insert(current)
                if let mod = model.modules[current] {
                    extensionSharedNames.insert(mod.name)
                    queue.append(contentsOf: mod.dependencies.map(\.module))
                }
            }
        }

        var findings = [Finding]()
        for moduleID in context.summary.scope.modules {
            guard let app = model.modules[moduleID], app.kind == .application else { continue }

            // Collect dynamic frameworks reachable from this app target.
            var dynamicNames = Set<String>()
            var queue = app.dependencies.map(\.module)
            var visited = Set<ModuleID>()
            while let depID = queue.popLast() {
                guard visited.insert(depID).inserted else { continue }
                if model.dynamicModules.contains(depID), !extensionSharedModules.contains(depID) {
                    if let mod = model.modules[depID] {
                        dynamicNames.insert(mod.name)
                    }
                }
                if let mod = model.modules[depID] {
                    queue.append(contentsOf: mod.dependencies.map(\.module))
                }
            }
            for embedded in app.embeddedFrameworks where !extensionSharedNames.contains(embedded) {
                dynamicNames.insert(embedded)
            }

            if dynamicNames.count > maxAllowed {
                let sorted = dynamicNames.sorted()
                findings.append(Finding(
                    id: "performance/excessive-dynamic-frameworks::\(FindingID.slug(app.name))",
                    rule: metadata.id,
                    severity: metadata.defaultSeverity,
                    category: metadata.category,
                    tags: metadata.tags,
                    scopeKind: .wholeScheme,
                    fileContext: .project,
                    filePath: model.displayPath(model.project.path),
                    target: app.name,
                    title: "\(app.name) embeds \(sorted.count) app-only dynamic frameworks (limit \(maxAllowed))",
                    message: "\(app.name) links \(sorted.count) dynamic frameworks not shared with any app extension, adding dyld pre-main launch overhead.",
                    help: metadata.recommendation,
                    confidence: metadata.confidence,
                    evidence: .object([
                        ("target", .string(app.name)),
                        ("count", .integer(sorted.count)),
                        ("threshold", .integer(maxAllowed)),
                        ("frameworks", .strings(sorted)),
                    ]),
                    fix: FindingFix(
                        kind: "link-statically",
                        summary: "Link app-only frameworks statically instead of dynamically.",
                        steps: [
                            "Change MACH_O_TYPE to staticlib (or SwiftPM `.library(..., type: .static)` / automatic linkage) for frameworks used only by \(app.name).",
                            "Keep dynamic linkage only for frameworks shared between \(app.name) and app extensions.",
                        ]
                    ),
                    locations: sorted.prefix(10).map { "\(app.name) -> \($0)" }
                ))
            }
        }
        return RuleOutput(findings: findings)
    }
}

// MARK: - 9. performance/unthinned-loose-assets

public struct UnthinnedLooseAssetsRule: Rule {
    public let metadata = RuleMetadata(
        id: "performance/unthinned-loose-assets",
        title: "Large loose PNG/JPEG assets outside Asset Catalogs",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["binary-size"],
        needs: [.projectModel, .assets],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["move-to-asset-catalog"],
        recommendation: "Move large loose PNG/JPEG images into an .xcassets Asset Catalog so App Thinning can slice them per device.",
        explanation: "Large raster images bundled directly as loose resources outside .xcassets bypass App Thinning and compression in Assets.car, inflating download and install size for every device."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        let maxBytes = context.config.thresholds.looseAssetMaxBytes
        let fm = FileManager.default
        var oversized = [(displayPath: String, bytes: Int, target: String)]()
        var seen = Set<String>()

        for moduleID in context.summary.scope.modules {
            guard let module = context.model.modules[moduleID],
                  module.origin.isFirstParty,
                  module.kind != .tests
            else { continue }

            for resource in module.resources {
                guard seen.insert(resource).inserted else { continue }
                let lower = resource.lowercased()
                guard !lower.contains(".xcassets/") && !lower.hasSuffix(".xcassets") else { continue }
                // Exclude iOS 26 Icon Composer bundles (`*.icon/Assets/*.png`).
                guard !lower.contains(".icon/") && !lower.hasSuffix(".icon") else { continue }
                guard lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") else { continue }
                guard let attrs = try? fm.attributesOfItem(atPath: resource),
                      let size = attrs[.size] as? Int,
                      size > maxBytes
                else { continue }
                oversized.append((context.model.displayPath(resource), size, module.name))
            }
        }

        guard !oversized.isEmpty else { return RuleOutput() }
        oversized.sort { ($0.bytes, $1.displayPath) > ($1.bytes, $0.displayPath) }

        let totalKB = oversized.reduce(0) { $0 + $1.bytes } / 1024
        let finding = Finding(
            id: "performance/unthinned-loose-assets::summary",
            rule: metadata.id,
            severity: metadata.defaultSeverity,
            category: metadata.category,
            tags: metadata.tags,
            scopeKind: .wholeScheme,
            fileContext: .project,
            filePath: oversized.first?.displayPath,
            target: oversized.first?.target,
            title: "\(oversized.count) large loose image \(oversized.count == 1 ? "asset" : "assets") outside .xcassets (\(totalKB) KB)",
            message: "Found \(oversized.count) PNG/JPEG \(oversized.count == 1 ? "file" : "files") larger than \(maxBytes / 1024) KB bundled outside an Asset Catalog, bypassing App Thinning.",
            help: metadata.recommendation,
            confidence: metadata.confidence,
            evidence: .object([
                ("count", .integer(oversized.count)),
                ("totalBytes", .integer(oversized.reduce(0) { $0 + $1.bytes })),
                ("thresholdBytes", .integer(maxBytes)),
                ("files", .array(oversized.prefix(20).map { item in
                    .object([
                        ("path", .string(item.displayPath)),
                        ("bytes", .integer(item.bytes)),
                        ("target", .string(item.target)),
                    ])
                })),
            ]),
            fix: FindingFix(
                kind: "move-to-asset-catalog",
                summary: "Move loose PNG/JPEG images into an `.xcassets` Asset Catalog.",
                steps: [
                    "Add each image to an `.xcassets` image set so Xcode compiles it into `Assets.car` with App Thinning.",
                    "Convert photographic PNGs to HEIC or compressed JPEG where transparency is not needed.",
                ]
            ),
            locations: oversized.prefix(10).map { "\($0.displayPath) (\($0.bytes / 1024) KB)" }
        )
        return RuleOutput(findings: [finding])
    }
}

// MARK: - 10. performance/release-size-settings

public struct ReleaseSizeSettingsRule: Rule {
    public let metadata = RuleMetadata(
        id: "performance/release-size-settings",
        title: "Suboptimal Release size/stripping build settings or ObjC +load",
        category: .performance,
        defaultSeverity: .warn,
        tags: ["binary-size", "launch"],
        needs: [.projectModel, .sourceAST],
        scopeSupport: .wholeScheme,
        confidence: .high,
        scored: true,
        fixKinds: ["set-build-setting", "remove-objc-load"],
        recommendation: "Enable DEAD_CODE_STRIPPING, STRIP_INSTALLED_PRODUCT, wholemodule compilation, and -O/-Osize in Release, and avoid Objective-C +load methods.",
        explanation: "Disabling Release stripping or optimization inflates app binary size and launch paging. Objective-C +load methods execute synchronously before main() on every launch."
    )

    public init() {}

    public func run(context: RuleContext) -> RuleOutput {
        var findings = [Finding]()
        let model = context.model

        // 1. Check Release build settings on first-party project targets.
        struct SettingCheck {
            let slug: String
            let key: String
            let badMatch: (String) -> Bool
            let title: String
            let recommendation: String
        }

        let checks: [SettingCheck] = [
            SettingCheck(
                slug: "dead-code-stripping",
                key: "DEAD_CODE_STRIPPING",
                badMatch: { $0.uppercased() == "NO" },
                title: "Release builds disable DEAD_CODE_STRIPPING",
                recommendation: "Set DEAD_CODE_STRIPPING = YES in Release."
            ),
            SettingCheck(
                slug: "strip-installed-product",
                key: "STRIP_INSTALLED_PRODUCT",
                badMatch: { $0.uppercased() == "NO" },
                title: "Release builds disable STRIP_INSTALLED_PRODUCT",
                recommendation: "Set STRIP_INSTALLED_PRODUCT = YES in Release."
            ),
            SettingCheck(
                slug: "release-compilation-mode",
                key: "SWIFT_COMPILATION_MODE",
                badMatch: { $0.lowercased() == "singlefile" },
                title: "Release builds use singlefile instead of wholemodule compilation",
                recommendation: "Set SWIFT_COMPILATION_MODE = wholemodule in Release."
            ),
            SettingCheck(
                slug: "release-optimization-level",
                key: "SWIFT_OPTIMIZATION_LEVEL",
                badMatch: { $0 == "-Onone" },
                title: "Release builds compile Swift with -Onone",
                recommendation: "Set SWIFT_OPTIMIZATION_LEVEL = -O or -Osize in Release."
            ),
        ]

        let projectTargets = context.summary.scope.modules.compactMap { model.modules[$0] }.filter {
            $0.origin == .project && $0.kind != .tests && $0.kind != .aggregate && !$0.releaseBuildSettings.isEmpty
        }

        for check in checks {
            let offending = projectTargets.filter { target in
                guard let val = target.releaseBuildSettings[check.key]?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                    return false
                }
                return check.badMatch(val)
            }
            guard !offending.isEmpty else { continue }
            let targetNames = offending.map(\.name).sorted()
            findings.append(Finding(
                id: "performance/release-size-settings::\(check.slug)",
                rule: metadata.id,
                severity: metadata.defaultSeverity,
                category: metadata.category,
                tags: ["binary-size"],
                scopeKind: .wholeScheme,
                fileContext: .project,
                filePath: model.displayPath(model.project.path),
                target: targetNames.first,
                title: check.title,
                message: "\(targetNames.count) Release \(targetNames.count == 1 ? "target sets" : "targets set") \(check.key) to a size/speed-degrading value.",
                help: check.recommendation,
                confidence: .high,
                evidence: .object([
                    ("setting", .string(check.key)),
                    ("targets", .strings(targetNames)),
                ]),
                fix: FindingFix(
                    kind: "set-build-setting",
                    summary: check.recommendation,
                    steps: ["Update \(check.key) in Release build settings for: \(targetNames.joined(separator: ", "))."]
                ),
                locations: targetNames.map { "\(model.displayPath(model.project.path)) (\($0))" }
            ))
        }

        // 2. Scan first-party Objective-C (.m / .mm) files for `+ (void)load`.
        var loadLocations = [String]()
        var seenFiles = Set<String>()
        for moduleID in context.summary.scope.modules {
            guard let module = model.modules[moduleID],
                  module.origin.isFirstParty,
                  module.kind != .tests
            else { continue }
            for source in module.sources where source.language == .cFamily {
                let lower = source.path.lowercased()
                guard lower.hasSuffix(".m") || lower.hasSuffix(".mm") else { continue }
                guard seenFiles.insert(source.path).inserted else { continue }
                guard let content = try? String(contentsOfFile: source.path, encoding: .utf8) else { continue }
                guard content.contains("load") else { continue }
                let lines = content.components(separatedBy: "\n")
                for (idx, line) in lines.enumerated() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("+"), trimmed.range(of: #"^\+\s*\(\s*void\s*\)\s*load\b"#, options: .regularExpression) != nil {
                        loadLocations.append("\(model.displayPath(source.path)):\(idx + 1)")
                    }
                }
            }
        }

        if !loadLocations.isEmpty {
            loadLocations.sort()
            findings.append(Finding(
                id: "performance/release-size-settings::objc-load",
                rule: metadata.id,
                severity: metadata.defaultSeverity,
                category: metadata.category,
                tags: ["launch"],
                scopeKind: .wholeScheme,
                fileContext: .project,
                filePath: loadLocations.first?.split(separator: ":").first.map(String.init),
                title: "Objective-C +load initializer slows pre-main launch (\(loadLocations.count) found)",
                message: "Objective-C `+ (void)load` methods run synchronously during dyld initialization before `main()`, delaying cold launch.",
                help: "Replace `+load` with lazy `+initialize` or explicit startup registration.",
                confidence: .high,
                evidence: .object([("locations", .strings(loadLocations))]),
                fix: FindingFix(
                    kind: "remove-objc-load",
                    summary: "Move work out of Objective-C `+load` into `+initialize` or explicit app startup.",
                    steps: [
                        "Remove `+ (void)load` implementations and register hooks lazily or during app launch.",
                    ]
                ),
                locations: loadLocations
            ))
        }

        return RuleOutput(findings: findings)
    }
}
