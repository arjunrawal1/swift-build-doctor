import Foundation

/// Known prebuilt XCFramework distribution for a third-party Swift package.
public struct PrebuiltBinaryEntry: Sendable, Equatable {
    public let packageIdentity: String
    public let fixKind: String
    public let distributionName: String
    public let distributionURL: String
    public let summary: String
    public let steps: [String]
    public let source: String

    public init(
        packageIdentity: String,
        fixKind: String,
        distributionName: String,
        distributionURL: String,
        summary: String,
        steps: [String],
        source: String
    ) {
        self.packageIdentity = packageIdentity
        self.fixKind = fixKind
        self.distributionName = distributionName
        self.distributionURL = distributionURL
        self.summary = summary
        self.steps = steps
        self.source = source
    }
}

/// Offline-first catalog of well-known Swift packages that publish official prebuilt XCFrameworks.
/// Network checks against GitHub Releases only run when `--online` is explicitly passed.
public enum PrebuiltBinaryRegistry {
    public static let bundled: [String: PrebuiltBinaryEntry] = [
        "lottie-ios": PrebuiltBinaryEntry(
            packageIdentity: "lottie-ios",
            fixKind: "replace-package-url",
            distributionName: "airbnb/lottie-spm",
            distributionURL: "https://github.com/airbnb/lottie-spm",
            summary: "Switch the package URL from airbnb/lottie-ios to airbnb/lottie-spm to consume the official prebuilt XCFramework.",
            steps: [
                "Replace https://github.com/airbnb/lottie-ios with https://github.com/airbnb/lottie-spm in your Xcode project or Package.swift.",
                "Keep the same version constraint and product import (`Lottie`).",
                "Resolve packages to update Package.resolved.",
            ],
            source: "bundled-registry"
        ),
        "purchases-ios": PrebuiltBinaryEntry(
            packageIdentity: "purchases-ios",
            fixKind: "binary-wrapper-package",
            distributionName: "RevenueCat.xcframework.zip",
            distributionURL: "https://github.com/RevenueCat/purchases-ios/releases",
            summary: "Consume the official RevenueCat.xcframework.zip release artifact via a local binaryTarget wrapper package.",
            steps: [
                "Locate the matching release on https://github.com/RevenueCat/purchases-ios/releases and copy the RevenueCat.xcframework.zip URL.",
                "Compute its checksum with `swift package compute-checksum RevenueCat.xcframework.zip`.",
                "Create a small local Swift package with `.binaryTarget(name: \"RevenueCat\", url: ..., checksum: ...)` and point targets at it.",
            ],
            source: "bundled-registry"
        ),
        "pulse": PrebuiltBinaryEntry(
            packageIdentity: "pulse",
            fixKind: "binary-wrapper-package",
            distributionName: "pulse-xcframeworks-ios.zip",
            distributionURL: "https://github.com/kean/Pulse/releases",
            summary: "Consume the prebuilt Pulse XCFramework release zip via a binaryTarget wrapper package.",
            steps: [
                "Download the matching Pulse XCFramework zip from https://github.com/kean/Pulse/releases.",
                "Wrap the XCFramework in a local `.binaryTarget` package with its SHA-256 checksum.",
                "Replace the source package dependency with the binary wrapper.",
            ],
            source: "bundled-registry"
        ),
        "nuke": PrebuiltBinaryEntry(
            packageIdentity: "nuke",
            fixKind: "binary-wrapper-package",
            distributionName: "nuke-xcframeworks-ios.zip",
            distributionURL: "https://github.com/kean/Nuke/releases",
            summary: "Consume the prebuilt Nuke XCFramework release zip via a binaryTarget wrapper package.",
            steps: [
                "Download the matching Nuke XCFramework zip from https://github.com/kean/Nuke/releases.",
                "Wrap the XCFramework in a local `.binaryTarget` package with its SHA-256 checksum.",
                "Replace the source package dependency with the binary wrapper.",
            ],
            source: "bundled-registry"
        ),
        "firebase-ios-sdk": PrebuiltBinaryEntry(
            packageIdentity: "firebase-ios-sdk",
            fixKind: "binary-wrapper-package",
            distributionName: "Firebase.zip",
            distributionURL: "https://github.com/firebase/firebase-ios-sdk/releases",
            summary: "Consume official prebuilt Firebase XCFrameworks from the matching GitHub release.",
            steps: [
                "Select the Firebase XCFrameworks matching your active products from the matching release archive.",
                "Reference them via `.binaryTarget` entries in a local wrapper package.",
                "Remove unused transitive source targets from the build graph.",
            ],
            source: "bundled-registry"
        ),
    ]

    public static func lookup(
        identity: String,
        location: String?,
        version: String?,
        online: Bool
    ) -> PrebuiltBinaryEntry? {
        let normalized = identity.lowercased()
        if let entry = bundled[normalized] {
            return entry
        }
        guard online, let location, let (owner, repo) = githubOwnerRepo(from: location) else {
            return nil
        }
        return queryGitHubReleaseForXCFramework(identity: normalized, owner: owner, repo: repo, version: version)
    }

    static func githubOwnerRepo(from location: String) -> (String, String)? {
        var trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(".git") {
            trimmed.removeLast(4)
        }
        if trimmed.hasPrefix("git@github.com:") {
            let tail = String(trimmed.dropFirst("git@github.com:".count))
            let parts = tail.split(separator: "/")
            guard parts.count >= 2 else { return nil }
            return (String(parts[0]), String(parts[1]))
        }
        guard let url = URL(string: trimmed),
              let host = url.host?.lowercased(),
              host == "github.com"
        else {
            return nil
        }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    private static func queryGitHubReleaseForXCFramework(
        identity: String,
        owner: String,
        repo: String,
        version: String?
    ) -> PrebuiltBinaryEntry? {
        let endpoint: String
        if let version, !version.isEmpty {
            endpoint = "https://api.github.com/repos/\(owner)/\(repo)/releases/tags/\(version)"
        } else {
            endpoint = "https://api.github.com/repos/\(owner)/\(repo)/releases/latest"
        }
        guard let result = try? Subprocess.run(
            "/usr/bin/env",
            ["curl", "-fsSL", "--max-time", "5", "-H", "Accept: application/vnd.github+json", endpoint]
        ), result.exitCode == 0 else {
            return nil
        }
        let payload = String(decoding: result.standardOutput, as: UTF8.self)
        guard let object = try? JSONC.parseNodeObject(payload),
              case let .array(assets) = object["assets"]
        else {
            return nil
        }
        for asset in assets {
            guard case let .object(dict) = asset,
                  case let .string(name) = dict["name"],
                  name.lowercased().contains("xcframework")
            else {
                continue
            }
            let downloadURL: String
            if case let .string(url) = dict["browser_download_url"] {
                downloadURL = url
            } else {
                downloadURL = "https://github.com/\(owner)/\(repo)/releases"
            }
            return PrebuiltBinaryEntry(
                packageIdentity: identity,
                fixKind: "binary-wrapper-package",
                distributionName: name,
                distributionURL: downloadURL,
                summary: "Consume the published \(name) release asset via a binaryTarget wrapper package.",
                steps: [
                    "Download \(downloadURL) and compute its SHA-256 checksum with `swift package compute-checksum`.",
                    "Reference it from a `.binaryTarget` in a local wrapper package.",
                    "Replace the source dependency on \(identity) with the binary wrapper.",
                ],
                source: "github-releases"
            )
        }
        return nil
    }
}
