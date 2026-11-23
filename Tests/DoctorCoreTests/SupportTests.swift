import Foundation
import Testing
@testable import DoctorCore

@Suite struct SHA256Tests {
    @Test func knownDigests() {
        #expect(SHA256.hexDigest(of: "") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256.hexDigest(of: "abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256.hexDigest(of: "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
            == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func inputLongerThanOneBlock() {
        let million = String(repeating: "a", count: 1_000_000)
        #expect(SHA256.hexDigest(of: million) == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }
}

@Suite struct PathsTests {
    @Test func normalize() {
        #expect(Paths.normalize("/a/b/../c/./d/") == "/a/c/d")
        #expect(Paths.normalize("/../a") == "/a")
        #expect(Paths.normalize("a//b/..") == "a")
        #expect(Paths.normalize("../a") == "../a")
        #expect(Paths.normalize("") == ".")
        #expect(Paths.normalize("/") == "/")
    }

    @Test func join() {
        #expect(Paths.join("/repo", "Sources/../App") == "/repo/App")
        #expect(Paths.join("/repo", "/elsewhere/x") == "/elsewhere/x")
        #expect(Paths.parent("/repo/App.xcodeproj") == "/repo")
        #expect(Paths.lastComponent("/repo/App.xcodeproj/") == "App.xcodeproj")
    }

    @Test func isWithin() {
        #expect(Paths.isWithin("/a/b/c", "/a/b"))
        #expect(Paths.isWithin("/a/b", "/a/b"))
        #expect(!Paths.isWithin("/a/bc", "/a/b"))
    }
}

@Suite struct PackageIdentityTests {
    @Test(arguments: [
        ("https://github.com/example/orbit-http", "orbit-http"),
        ("https://github.com/example/Tiny-Log.git", "tiny-log"),
        ("https://github.com/example/GRDB.swift.git/", "grdb.swift"),
        ("git@github.com:example/Thing.git", "thing"),
        ("/Users/me/Projects/MyPackage", "mypackage"),
    ])
    func identity(url: String, expected: String) {
        #expect(PackageIdentity.from(url: url) == expected)
    }
}

@Suite struct JSONValueTests {
    @Test func serializesInOrderWithStableNumbers() {
        let value = JSONValue.object([
            ("b", 1),
            ("a", .array([true, .null, "x\"y\n"])),
            ("share", .fraction(0.5)),
            ("empty", .object([])),
            ("none", .array([])),
        ])
        #expect(value.serialized() == """
        {
          "b": 1,
          "a": [
            true,
            null,
            "x\\"y\\n"
          ],
          "share": 0.5000,
          "empty": {},
          "none": []
        }

        """)
    }

    @Test func fixedPointRounding() {
        #expect(JSONValue.fixed(0.12345, places: 4) == "0.1235")
        #expect(JSONValue.fixed(1, places: 4) == "1.0000")
        #expect(JSONValue.fixed(0.00004, places: 4) == "0.0000")
        #expect(JSONValue.fixed(12.5, places: 1) == "12.5")
    }

    @Test func parsesAsJSON() throws {
        let value = JSONValue.object([("path", "a/b"), ("unicode", "é ✓"), ("control", "\u{01}")])
        let parsed = try JSONSerialization.jsonObject(with: Data(value.serialized().utf8)) as? [String: String]
        #expect(parsed == ["path": "a/b", "unicode": "é ✓", "control": "\u{01}"])
    }
}

@Suite struct FormattingTests {
    @Test func numbers() {
        #expect(Formatting.grouped(0) == "0")
        #expect(Formatting.grouped(999) == "999")
        #expect(Formatting.grouped(1000) == "1,000")
        #expect(Formatting.grouped(1_234_567) == "1,234,567")
        #expect(Formatting.lines(9_999) == "9,999")
        #expect(Formatting.lines(804_603) == "805k")
        #expect(Formatting.percent(0.556) == "56%")
        #expect(Formatting.count(1, "module") == "1 module")
        #expect(Formatting.count(2, "dependency", "dependencies") == "2 dependencies")
    }

    @Test func table() {
        let table = Formatting.table([["NAME", "FILES"], ["a", "1,000"], ["longer", "2"]], rightAligned: [1])
        #expect(table == """
        NAME    FILES
        a       1,000
        longer      2
        """)
    }
}

@Suite struct SourceLanguageTests {
    @Test func byExtension() {
        #expect(SourceLanguage(path: "/a/B.swift") == .swift)
        #expect(SourceLanguage(path: "/a/b.mm") == .cFamily)
        #expect(SourceLanguage(path: "/a/b.cpp") == .cFamily)
        #expect(SourceLanguage(path: "/a/b.h") == nil)
        #expect(SourceLanguage(path: "/a.swift/README") == nil)
        #expect(SourceLanguage(path: "/a/.swift") == nil)
    }
}
