import Foundation

/// Reads `.github/workflows/*.{yml,yaml}` for `xcodebuild` flags, build-setting overrides,
/// and Xcode toolchain version hints.
enum CIWorkflowReader {
    private static let knownFlags = [
        "-onlyUsePackageVersionsFromResolvedFile",
        "-disableAutomaticPackageResolution",
        "-clonedSourcePackagesDirPath",
        "-skipPackageUpdates",
    ]

    static func read(root: String) -> CIWorkflowInfo {
        let directory = "\(root)/.github/workflows"
        guard Paths.isDirectory(directory),
              let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return CIWorkflowInfo()
        }
        let filenames = entries
            .filter { $0.hasSuffix(".yml") || $0.hasSuffix(".yaml") }
            .sorted()

        var info = CIWorkflowInfo(files: filenames.map { ".github/workflows/\($0)" })
        var versions = Set<String>()
        for filename in filenames {
            let relPath = ".github/workflows/\(filename)"
            guard let text = try? String(contentsOfFile: "\(directory)/\(filename)", encoding: .utf8) else { continue }
            parse(text: text, relativePath: relPath, into: &info, versions: &versions)
        }
        info.xcodeVersions = versions.sorted()
        return info
    }

    static func parse(text: String, relativePath: String? = nil, into info: inout CIWorkflowInfo, versions: inout Set<String>) {
        // Collapse backslash line continuations so multi-line xcodebuild invocations parse cleanly.
        let joined = text.replacingOccurrences(of: "\\\r\n", with: " ")
            .replacingOccurrences(of: "\\\n", with: " ")

        for flag in knownFlags where joined.contains(flag) {
            info.xcodebuildFlags.insert(flag)
            if let relativePath {
                var list = info.flagFiles[flag] ?? []
                if !list.contains(relativePath) {
                    list.append(relativePath)
                    list.sort()
                    info.flagFiles[flag] = list
                }
            }
        }

        // Extract KEY=VALUE build setting overrides on lines mentioning xcodebuild.
        var invokesXcodebuild = false
        for rawLine in joined.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.contains("xcodebuild") {
                invokesXcodebuild = true
                for token in line.split(whereSeparator: { $0.isWhitespace }) {
                    let word = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"';"))
                    guard let equals = word.firstIndex(of: "=") else { continue }
                    let key = String(word[..<equals])
                    let value = String(word[word.index(after: equals)...])
                    guard !key.isEmpty, !value.isEmpty,
                          key.allSatisfy({ ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") || $0 == "_" }),
                          key.first?.isLetter == true else { continue }
                    info.commandLineSettings[key] = value
                    if let relativePath {
                        var list = info.settingFiles[key] ?? []
                        if !list.contains(relativePath) {
                            list.append(relativePath)
                            list.sort()
                            info.settingFiles[key] = list
                        }
                    }
                }
            }
            // Look for Xcode version paths such as Xcode_26.2.app or Xcode_27.app.
            if let range = line.range(of: #"Xcode[_ -]?(\d+(?:\.\d+)?)"#, options: .regularExpression) {
                let matched = String(line[range])
                if let versionRange = matched.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression) {
                    versions.insert(String(matched[versionRange]))
                }
            }
        }
        if invokesXcodebuild, let relativePath, !info.xcodebuildFiles.contains(relativePath) {
            info.xcodebuildFiles.append(relativePath)
            info.xcodebuildFiles.sort()
        }
    }
}
