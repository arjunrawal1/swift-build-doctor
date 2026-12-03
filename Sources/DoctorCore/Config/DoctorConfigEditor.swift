import Foundation

/// Edits or creates `doctor.config.json` on disk for `swift-doctor rules set|enable|disable|category|ignore-tag|unignore-tag`.
public enum DoctorConfigEditor {
    public static let defaultSchemaURL = "https://arjunrawal1.github.io/swift-doctor/schemas/doctor.config.schema.json"

    /// Resolves the target config file path in `directory` (updating an existing discovered file,
    /// or creating `<directory>/doctor.config.json`).
    public static func targetPath(in directory: String) -> String {
        if let existing = DoctorConfig.discover(startingAt: directory) {
            return existing
        }
        return URL(fileURLWithPath: directory).appendingPathComponent("doctor.config.json").path
    }

    @discardableResult
    public static func setRule(_ ruleID: String, setting: RuleSetting, in directory: String) throws -> String {
        let path = targetPath(in: directory)
        var root = try loadMutableObject(at: path)
        var rules = (root["rules"] as? [String: Any]) ?? [:]
        rules[ruleID] = setting.rawValue
        root["rules"] = rules
        try writeObject(root, to: path)
        return path
    }

    @discardableResult
    public static func setCategory(_ pillar: Pillar, setting: RuleSetting, in directory: String) throws -> String {
        let path = targetPath(in: directory)
        var root = try loadMutableObject(at: path)
        var categories = (root["categories"] as? [String: Any]) ?? [:]
        categories[pillar.rawValue] = setting.rawValue
        root["categories"] = categories
        try writeObject(root, to: path)
        return path
    }

    @discardableResult
    public static func ignoreTag(_ tag: String, in directory: String) throws -> String {
        let path = targetPath(in: directory)
        var root = try loadMutableObject(at: path)
        var ignore = (root["ignore"] as? [String: Any]) ?? [:]
        var tags = (ignore["tags"] as? [String]) ?? []
        if !tags.contains(tag) {
            tags.append(tag)
            tags.sort()
        }
        ignore["tags"] = tags
        root["ignore"] = ignore
        try writeObject(root, to: path)
        return path
    }

    @discardableResult
    public static func unignoreTag(_ tag: String, in directory: String) throws -> String {
        let path = targetPath(in: directory)
        var root = try loadMutableObject(at: path)
        var ignore = (root["ignore"] as? [String: Any]) ?? [:]
        var tags = (ignore["tags"] as? [String]) ?? []
        tags.removeAll { $0 == tag }
        ignore["tags"] = tags
        root["ignore"] = ignore
        try writeObject(root, to: path)
        return path
    }

    private static func loadMutableObject(at path: String) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: path) else {
            return ["$schema": defaultSchemaURL]
        }
        let text = try String(contentsOfFile: path, encoding: .utf8)
        return try JSONC.parseObject(text, sourcePath: path)
    }

    private static func writeObject(_ object: [String: Any], to path: String) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard var string = String(data: data, encoding: .utf8) else {
            throw ConfigError.invalidSyntax(path: path, detail: "failed to encode config as UTF-8")
        }
        if !string.hasSuffix("\n") {
            string.append("\n")
        }
        try string.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
