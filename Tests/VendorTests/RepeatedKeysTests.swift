import Foundation
import PathKit
@testable import ProjectSpec
import Testing
import TestSupport

/// Patch 0004: a mapping that repeats a key loads, and the last value wins, as in the released
/// `xcodegen` binary.
@Suite struct RepeatedKeysTests {
    @Test func lastScalarWins() throws {
        let yaml = """
        name: First
        other: kept
        name: Last
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        #expect(loaded["name"] as? String == "Last")
        #expect(loaded["other"] as? String == "kept")
    }

    @Test func nestedMappingIsReplacedNotMerged() throws {
        let yaml = """
        options:
          first: 1
          shared: a
        name: Example
        options:
          shared: b
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        let options = try #require(loaded["options"] as? [String: Any])
        #expect(options["first"] == nil)
        #expect(options["shared"] as? String == "b")
        #expect(loaded["name"] as? String == "Example")
    }

    @Test func repeatedKeyInsideNestedMapping() throws {
        let yaml = """
        options:
          flag: true
          # A comment between the two.
          other: 1
          flag: false
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        let options = try #require(loaded["options"] as? [String: Any])
        #expect(options["flag"] as? Bool == false)
        #expect(options["other"] as? Int == 1)
    }

    @Test func threeOccurrences() throws {
        let yaml = """
        key: 1
        key: 2
        key: 3
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        #expect(loaded["key"] as? Int == 3)
    }

    @Test func severalRepeatedKeysInOneMapping() throws {
        let yaml = """
        a: 1
        b: 1
        a: 2
        b: 2
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        #expect(loaded["a"] as? Int == 2)
        #expect(loaded["b"] as? Int == 2)
    }

    @Test func sequenceAtTheKeysIndentation() throws {
        let yaml = """
        list:
        - one
        - two
        name: Example
        list:
        - three
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        #expect(loaded["list"] as? [String] == ["three"])
        #expect(loaded["name"] as? String == "Example")
    }

    @Test func blockScalarValue() throws {
        let yaml = """
        script: |
          echo first
            echo indented
        script: |
          echo last
        name: Example
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        #expect(loaded["script"] as? String == "echo last\n")
        #expect(loaded["name"] as? String == "Example")
    }

    @Test func quotedKeys() throws {
        let yaml = """
        "quoted key": 1
        "quoted key": 2
        """
        let loaded = try loadYamlDictionary(contents: yaml)
        #expect(loaded["quoted key"] as? Int == 2)
    }

    @Test func commentAboveTheNextEntryIsKept() throws {
        let yaml = """
        key: 1
        # Describes other.
        other: 2
        key: 3
        """
        let cleaned = try removingRepeatedKeys(from: yaml)
        #expect(cleaned == """
        # Describes other.
        other: 2
        key: 3
        """)
    }

    @Test func documentWithoutRepeatedKeysIsUnchanged() throws {
        let yaml = """
        name: Example
        targets:
          App:
            type: application
        """
        #expect(try removingRepeatedKeys(from: yaml) == yaml)
    }

    @Test func flowStyleRepeatedKeyIsAnError() {
        #expect(throws: (any Error).self) {
            try loadYamlDictionary(contents: "options: {a: 1, a: 2}")
        }
    }

    @Test func repeatedKeyInSequenceItemIsAnError() {
        let yaml = """
        items:
          - name: first
            name: second
        """
        #expect(throws: (any Error).self) {
            try loadYamlDictionary(contents: yaml)
        }
    }

    @Test func otherYamlErrorsStillThrow() {
        #expect(throws: (any Error).self) {
            try loadYamlDictionary(contents: "key: [unclosed")
        }
    }

    @Test func specFixtureLoadsWithTheLastValues() throws {
        let spec = Fixtures.project("spec-repeated-keys").appendingPathComponent("project.yml")
        let project = try Project(path: Path(spec.path))
        #expect(project.options.bundleIdPrefix == "com.example.last")
        let target = try #require(project.targets.first)
        #expect(target.sources.map(\.path) == ["App"])
        #expect(target.settings.buildSettings["PRODUCT_NAME"]?.stringValue == "Last")
        #expect(loadOrderedTargetNames(contents: try String(contentsOf: spec, encoding: .utf8)) == ["App"])
    }
}
