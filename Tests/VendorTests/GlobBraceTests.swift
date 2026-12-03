import Foundation
import Testing
import TestSupport
@testable import XcodeGenCore

/// Patch 0002: `{a,b}` alternatives match the same files whether `glob` expands them (glibc,
/// Darwin) or the vendored code does (musl).
@Suite struct GlobBraceTests {
    @Test func expandsOneGroup() {
        #expect(Glob.expandBraces(pattern: "a/*.{swift,m}") == ["a/*.swift", "a/*.m"])
    }

    @Test func expandsSeveralGroups() {
        #expect(Glob.expandBraces(pattern: "{a,b}/{c,d}") == ["a/c", "a/d", "b/c", "b/d"])
    }

    @Test func expandsNestedGroups() {
        #expect(Glob.expandBraces(pattern: "x{a,b{1,2}}y") == ["xay", "xb1y", "xb2y"])
    }

    @Test func leavesOtherPatternsAlone() {
        #expect(Glob.expandBraces(pattern: "a/**/*.swift") == ["a/**/*.swift"])
        #expect(Glob.expandBraces(pattern: "a/{unclosed") == ["a/{unclosed"])
    }

    @Test func bracePatternMatchesFiles() throws {
        let directory = try TemporaryDirectory()
        try directory.write("", to: "One.swift")
        try directory.write("", to: "Two.m")
        try directory.write("", to: "Three.txt")
        try directory.write("", to: "Nested/Four.swift")

        let flat = Glob(pattern: "\(directory.url.path)/*.{swift,m}")
        #expect(flat.map { URL(fileURLWithPath: $0).lastPathComponent } == ["One.swift", "Two.m"])

        let recursive = Glob(pattern: "\(directory.url.path)/**/*.{swift,m}")
        #expect(recursive.map { URL(fileURLWithPath: $0).lastPathComponent }.sorted() == ["Four.swift", "One.swift", "Two.m"])
    }
}
