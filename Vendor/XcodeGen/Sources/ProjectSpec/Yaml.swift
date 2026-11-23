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
    var attempts = 0
    while true {
        do {
            _ = try Yams.compose(yaml: contents)
            return contents
        } catch let error as YamlError {
            // Yams reports the names of the repeated keys of one mapping, and the position of
            // the first occurrence of the first of them.
            guard case let .duplicatedKeysInMapping(duplicates, context) = error, attempts < 1000 else {
                throw error
            }
            attempts += 1
            var lines = contents.components(separatedBy: "\n")
            let start = context.mark.line - 1
            let indent = context.mark.column - 1
            guard lines.indices.contains(start), indent >= 0 else {
                throw error
            }
            let keyLine = lines[start]
            let key = keyLine.dropFirst(indent)
            guard keyLine.prefix(indent).allSatisfy({ $0 == " " }),
                  duplicates.contains(where: { duplicate in
                      ["\(duplicate):", "\"\(duplicate)\":", "'\(duplicate)':"].contains { key.hasPrefix($0) }
                  }) else {
                throw error
            }
            // The entry ends before the next line that is indented no deeper than its key. A
            // block sequence may sit at the key's own indentation.
            var end = start + 1
            while end < lines.count {
                let line = lines[end]
                let text = line.trimmingCharacters(in: .whitespaces)
                let lineIndent = line.prefix { $0 == " " }.count
                let continuesEntry = text.isEmpty
                    || text.hasPrefix("#")
                    || lineIndent > indent
                    || (lineIndent == indent && (text == "-" || text.hasPrefix("- ")))
                if !continuesEntry {
                    break
                }
                end += 1
            }
            // Comments and blank lines directly above the next entry stay with that entry.
            while end > start + 1 {
                let text = lines[end - 1].trimmingCharacters(in: .whitespaces)
                guard text.isEmpty || text.hasPrefix("#") else { break }
                end -= 1
            }
            lines.removeSubrange(start..<end)
            contents = lines.joined(separator: "\n")
        }
    }
}
