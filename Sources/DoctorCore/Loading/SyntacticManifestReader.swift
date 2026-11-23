import Foundation

/// Reads a package manifest without evaluating it, for machines with no Swift toolchain.
///
/// It understands manifests written as literals: `Package(name:products:dependencies:targets:)`
/// with array literals of `.target(...)`, `.product(...)` and `.package(...)` calls. Anything
/// computed, such as targets built by a helper function or appended after the initialiser, is
/// not seen. The result is always marked approximate.
enum SyntacticManifestReader {
    static func read(packageDirectory: String) throws -> PackageManifest {
        let path = "\(packageDirectory)/Package.swift"
        guard let data = FileManager.default.contents(atPath: path) else {
            throw DoctorError("\(packageDirectory) has no Package.swift.")
        }
        return parse(source: String(decoding: data, as: UTF8.self), packageDirectory: packageDirectory)
    }

    static func parse(source: String, packageDirectory: String) -> PackageManifest {
        let toolsVersion = toolsVersion(in: source)
        let text = SwiftSource.strippingComments(source)

        var name = Paths.lastComponent(packageDirectory)
        var products = [PackageManifest.Product]()
        var dependencies = [PackageManifest.Dependency]()
        var targets = [PackageManifest.Target]()

        if let body = SwiftSource.firstCall(named: "Package", in: Substring(text)) {
            let arguments = SwiftSource.labeledArguments(body)
            if let value = arguments["name"], let literal = SwiftSource.stringLiteral(value) {
                name = literal
            }
            for element in SwiftSource.arrayElements(arguments["products"]) {
                guard let call = SwiftSource.call(element) else { continue }
                let fields = SwiftSource.labeledArguments(call.body)
                guard let productName = fields["name"].flatMap(SwiftSource.stringLiteral) else { continue }
                let productTargets = SwiftSource.arrayElements(fields["targets"]).compactMap(SwiftSource.stringLiteral)
                products.append(.init(name: productName, targets: productTargets))
            }
            for element in SwiftSource.arrayElements(arguments["dependencies"]) {
                guard let call = SwiftSource.call(element), call.name == "package" else { continue }
                if let dependency = dependency(SwiftSource.labeledArguments(call.body), packageDirectory: packageDirectory) {
                    dependencies.append(dependency)
                }
            }
            for element in SwiftSource.arrayElements(arguments["targets"]) {
                guard let call = SwiftSource.call(element), let target = target(kind: call.name, body: call.body) else { continue }
                targets.append(target)
            }
        }

        return PackageManifest(
            name: name,
            toolsVersion: toolsVersion,
            dependencies: dependencies,
            products: products,
            targets: targets,
            isApproximate: true
        )
    }

    private static func toolsVersion(in source: String) -> [Int] {
        guard let firstLine = source.split(separator: "\n", omittingEmptySubsequences: true).first,
              let marker = firstLine.range(of: "swift-tools-version") else {
            return []
        }
        let version = firstLine[marker.upperBound...].drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." }
        return version.split(separator: ".").prefix(3).compactMap { Int($0) }
    }

    private static func dependency(_ fields: [String: Substring], packageDirectory: String) -> PackageManifest.Dependency? {
        let explicitName = fields["name"].flatMap(SwiftSource.stringLiteral)
        if let path = fields["path"].flatMap(SwiftSource.stringLiteral) {
            let normalized = Paths.join(packageDirectory, path)
            return .init(identity: PackageIdentity.from(directory: normalized), location: .fileSystem(path: normalized), explicitName: explicitName)
        }
        if let url = fields["url"].flatMap(SwiftSource.stringLiteral) {
            return .init(identity: PackageIdentity.from(url: url), location: .remote(url: url), explicitName: explicitName)
        }
        if let id = fields["id"].flatMap(SwiftSource.stringLiteral) {
            return .init(identity: id.lowercased(), location: .remote(url: nil), explicitName: explicitName)
        }
        return nil
    }

    private static func target(kind: String, body: Substring) -> PackageManifest.Target? {
        let kinds: [String: PackageManifest.TargetKind] = [
            "target": .regular, "executableTarget": .executable, "testTarget": .test, "systemLibrary": .system,
            "binaryTarget": .binary, "plugin": .plugin, "macro": .macro,
        ]
        guard let targetKind = kinds[kind] else { return nil }
        let fields = SwiftSource.labeledArguments(body)
        guard let name = fields["name"].flatMap(SwiftSource.stringLiteral) else { return nil }

        let dependencies = SwiftSource.arrayElements(fields["dependencies"]).compactMap(targetDependency)
        let plugins = SwiftSource.arrayElements(fields["plugins"]).compactMap(targetDependency)
        let resources = SwiftSource.arrayElements(fields["resources"]).compactMap { element -> PackageManifest.Resource? in
            guard let call = SwiftSource.call(element),
                  let path = SwiftSource.splitTopLevel(call.body).first.flatMap(SwiftSource.stringLiteral) else { return nil }
            return .init(path: path, isCopy: call.name == "copy")
        }
        return .init(
            name: name,
            kind: targetKind,
            path: fields["path"].flatMap(SwiftSource.stringLiteral),
            exclude: SwiftSource.arrayElements(fields["exclude"]).compactMap(SwiftSource.stringLiteral),
            sources: fields["sources"].map { SwiftSource.arrayElements($0).compactMap(SwiftSource.stringLiteral) },
            resources: resources,
            dependencies: dependencies,
            plugins: plugins
        )
    }

    private static func targetDependency(_ element: Substring) -> PackageManifest.TargetDependency? {
        if let name = SwiftSource.stringLiteral(element) {
            return .init(name: name, kind: .byName, platforms: nil)
        }
        guard let call = SwiftSource.call(element) else { return nil }
        let fields = SwiftSource.labeledArguments(call.body)
        guard let name = fields["name"].flatMap(SwiftSource.stringLiteral) else { return nil }

        var platforms: Set<String>?
        if let condition = fields["condition"].flatMap(SwiftSource.call), condition.name == "when" {
            let names = SwiftSource.arrayElements(SwiftSource.labeledArguments(condition.body)["platforms"])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "." }.lowercased() }
            if !names.isEmpty {
                platforms = Set(names)
            }
        }

        let package = fields["package"].flatMap(SwiftSource.stringLiteral)
        switch call.name {
        case "product": return .init(name: name, kind: .product(package: package), platforms: platforms)
        case "target": return .init(name: name, kind: .target, platforms: platforms)
        case "byName": return .init(name: name, kind: .byName, platforms: platforms)
        case "plugin": return .init(name: name, kind: package == nil ? .byName : .product(package: package), platforms: nil)
        default: return nil
        }
    }
}

/// Just enough reading of Swift source to pick literals out of a manifest.
enum SwiftSource {
    /// Replaces comments with spaces, leaving string literals alone.
    static func strippingComments(_ source: String) -> String {
        var result = ""
        result.reserveCapacity(source.count)
        var index = source.startIndex
        var inString = false
        while index < source.endIndex {
            let character = source[index]
            let next = source.index(after: index)
            if inString {
                result.append(character)
                if character == "\\", next < source.endIndex {
                    result.append(source[next])
                    index = source.index(after: next)
                    continue
                }
                if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
                result.append(character)
            } else if character == "/", next < source.endIndex, source[next] == "/" {
                while index < source.endIndex, source[index] != "\n" {
                    index = source.index(after: index)
                }
                continue
            } else if character == "/", next < source.endIndex, source[next] == "*" {
                var depth = 0
                while index < source.endIndex {
                    let following = source.index(after: index)
                    if source[index] == "/", following < source.endIndex, source[following] == "*" {
                        depth += 1
                        index = source.index(after: following)
                    } else if source[index] == "*", following < source.endIndex, source[following] == "/" {
                        depth -= 1
                        index = source.index(after: following)
                        if depth == 0 { break }
                    } else {
                        if source[index] == "\n" { result.append("\n") }
                        index = following
                    }
                }
                result.append(" ")
                continue
            } else {
                result.append(character)
            }
            index = next
        }
        return result
    }

    /// The index after the bracket that closes the one at `open`.
    private static func end(ofBracketAt open: Substring.Index, in text: Substring) -> Substring.Index? {
        var depth = 0
        var inString = false
        var index = open
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if character == "\\" {
                    index = text.index(after: index)
                    if index >= text.endIndex { return nil }
                } else if character == "\"" {
                    inString = false
                }
            } else {
                switch character {
                case "\"": inString = true
                case "(", "[", "{": depth += 1
                case ")", "]", "}":
                    depth -= 1
                    if depth == 0 { return text.index(after: index) }
                default: break
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// The arguments of the first call to `name` that is not a member access, such as
    /// `Package(...)`.
    static func firstCall(named name: String, in text: Substring) -> Substring? {
        var searchStart = text.startIndex
        while let range = text.range(of: name + "(", range: searchStart..<text.endIndex) {
            searchStart = range.upperBound
            if range.lowerBound > text.startIndex {
                let previous = text[text.index(before: range.lowerBound)]
                if previous.isLetter || previous.isNumber || previous == "_" || previous == "." {
                    continue
                }
            }
            let open = text.index(before: range.upperBound)
            guard let end = end(ofBracketAt: open, in: text) else { return nil }
            return text[range.upperBound..<text.index(before: end)]
        }
        return nil
    }

    /// Splits at commas that are not inside brackets or strings.
    static func splitTopLevel(_ text: Substring) -> [Substring] {
        var parts = [Substring]()
        var depth = 0
        var inString = false
        var partStart = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if character == "\\" {
                    index = text.index(after: index)
                    if index >= text.endIndex { break }
                } else if character == "\"" {
                    inString = false
                }
            } else {
                switch character {
                case "\"": inString = true
                case "(", "[", "{": depth += 1
                case ")", "]", "}": depth -= 1
                case "," where depth == 0:
                    parts.append(text[partStart..<index])
                    partStart = text.index(after: index)
                default: break
                }
            }
            index = text.index(after: index)
        }
        parts.append(text[partStart...])
        return parts.filter { !$0.allSatisfy(\.isWhitespace) }
    }

    /// The labelled arguments of a call. Unlabelled arguments are dropped.
    static func labeledArguments(_ body: Substring) -> [String: Substring] {
        var arguments = [String: Substring]()
        for part in splitTopLevel(body) {
            let trimmed = part.drop(while: \.isWhitespace)
            let label = trimmed.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            let rest = trimmed[label.endIndex...].drop(while: \.isWhitespace)
            if !label.isEmpty, rest.first == ":" {
                arguments[String(label)] = rest.dropFirst()
            }
        }
        return arguments
    }

    /// The value of a plain string literal.
    static func stringLiteral(_ text: Substring) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\""), !trimmed.hasPrefix("\"\"\"") else {
            return nil
        }
        let inner = trimmed.dropFirst().dropLast()
        guard !inner.contains("\""), !inner.contains("\\(") else { return nil }
        return String(inner)
    }

    /// The elements of an array literal, or nothing if the text is not one.
    static func arrayElements(_ text: Substring?) -> [Substring] {
        guard let text else { return [] }
        let trimmed = text.drop(while: \.isWhitespace)
        guard trimmed.first == "[", let end = end(ofBracketAt: trimmed.startIndex, in: trimmed) else {
            return []
        }
        // `[...] + other` is not a literal the reader can trust.
        guard trimmed[end...].allSatisfy(\.isWhitespace) else { return [] }
        return splitTopLevel(trimmed[trimmed.index(after: trimmed.startIndex)..<trimmed.index(before: end)])
    }

    /// `.name(body)` or `Type.name(body)`.
    static func call(_ text: Substring) -> (name: String, body: Substring)? {
        let trimmed = text.drop(while: \.isWhitespace)
        guard let open = trimmed.firstIndex(of: "("),
              let end = end(ofBracketAt: open, in: trimmed),
              trimmed[end...].allSatisfy(\.isWhitespace) else {
            return nil
        }
        let callee = trimmed[..<open]
        guard let name = callee.split(separator: ".").last, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
            return nil
        }
        return (String(name), trimmed[trimmed.index(after: open)..<trimmed.index(before: end)])
    }
}
