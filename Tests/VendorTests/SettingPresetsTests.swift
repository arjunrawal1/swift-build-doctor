import ProjectSpec
import Testing
import XcodeGenKit

/// Patch 0003: XcodeGen's setting presets are compiled into the executable.
@Suite(.serialized) struct SettingPresetsTests {
    @Test func basePresetLoads() throws {
        let settings = try #require(SettingsPresetFile.base.getBuildSettings())
        #expect(!settings.isEmpty)
    }

    @Test func debugPresetDisablesOptimization() throws {
        let settings = try #require(SettingsPresetFile.config(.debug).getBuildSettings())
        #expect(settings["SWIFT_OPTIMIZATION_LEVEL"]?.stringValue == "-Onone")
        #expect(settings["ONLY_ACTIVE_ARCH"] != nil)
    }

    @Test func platformPresetLoads() throws {
        let settings = try #require(SettingsPresetFile.platform(.iOS).getBuildSettings())
        #expect(settings["SDKROOT"]?.stringValue == "iphoneos")
    }
}
