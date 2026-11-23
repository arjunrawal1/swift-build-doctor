import Foundation
import PathKit
import Yams

public func loadYamlDictionary(path: Path) throws -> [String: Any] {
    let string: String = try path.read()
    return try loadYamlDictionary(contents: string)
}

public func loadYamlDictionary(contents: String) throws -> [String: Any] {
    if contents.isEmpty {
        return [:]
    }

    let resolver = Resolver.default
        .removing(.null) // remove rule so that empty quotes are treated as empty strings

    let contents = try removingRepeatedKeys(from: contents)
    guard let yaml = try Yams.load(yaml: contents, resolver) else {
        return [:]
    }
    return yaml as? [String: Any] ?? [:]
}

public func loadOrderedTargetNames(contents: String) -> [String] {
    guard !contents.isEmpty else { return [] }
    guard let contents = try? removingRepeatedKeys(from: contents),
          let node = try? Yams.compose(yaml: contents),
          let rootMapping = node.mapping,
          let targetsNode = rootMapping["targets"],
          let targetsMapping = targetsNode.mapping else {
        return []
    }
    return targetsMapping.compactMap { key, _ in key.string }
}

public func dumpYamlDictionary(_ dictionary: [String: Any], path: Path) throws {
    let uncluttered = (dictionary as [String: Any?]).removingEmptyArraysDictionariesAndNils()
    let string: String = try Yams.dump(object: uncluttered)
    try path.write(string)
}

/// swift-build-doctor: the released `xcodegen` binary is built with Yams 5.0.1, which accepts a
/// mapping that repeats a key and keeps the last value. Yams 5.2 and later reject it. A spec that
/// XcodeGen loads must load here too, so earlier occurrences of a repeated key are removed before
/// parsing. Only block-style keys that start their line are handled; anything else rethrows.
func removingRepeatedKeys(from contents: String) throws -> String {
    var contents = contents
    for _ in 0..<64 {
        do {
            _ = try Yams.compose(yaml: contents)
            return contents
        } catch let error as YamlError {
            guard case let .duplicatedKeysInMapping(duplicates, _) = error else {
                throw error
            }
            var lines = contents.components(separatedBy: "\n")
            var removed = IndexSet()
            for nodes in duplicates.values {
                let marks = nodes.compactMap(\.mark).sorted { ($0.line, $0.column) < ($1.line, $1.column) }
                for mark in marks.dropLast() {
                    let start = mark.line - 1
                    let indent = mark.column - 1
                    guard lines.indices.contains(start),
                          lines[start].prefix(indent).allSatisfy({ $0 == " " }) else {
                        throw error
                    }
                    var end = start + 1
                    while end < lines.count {
                        let line = lines[end]
                        let text = line.trimmingCharacters(in: .whitespaces)
                        let lineIndent = line.prefix { $0 == " " }.count
                        if !text.isEmpty, !text.hasPrefix("#"), lineIndent <= indent {
                            break
                        }
                        end += 1
                    }
                    removed.insert(integersIn: start..<end)
                }
            }
            lines = lines.enumerated().filter { !removed.contains($0.offset) }.map(\.element)
            contents = lines.joined(separator: "\n")
        }
    }
    return contents
}
