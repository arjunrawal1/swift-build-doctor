import Foundation
import JSONUtilities
import PathKit
import ProjectSpec
import XcodeProj
import Yams

extension Project {

    public func getProjectBuildSettings(config: Config) -> BuildSettings {
        var buildSettings: BuildSettings = [:]

        // set project SDKROOT is a single platform
        if let firstPlatform = targets.first?.platform,
           targets.allSatisfy({ $0.platform == firstPlatform })
        {
            buildSettings["SDKROOT"] = .string(firstPlatform.sdkRoot)
        }

        if let type = config.type, options.settingPresets.applyProject {
            buildSettings += SettingsPresetFile.base.getBuildSettings()
            buildSettings += SettingsPresetFile.config(type).getBuildSettings()
        }

        // apply custom platform version
        for platform in Platform.allCases {
            if let version = options.deploymentTarget.version(for: platform) {
                buildSettings[platform.deploymentTargetSetting] = .string(version.deploymentTarget)
            }
        }

        // Prevent setting presets from overwriting settings in project xcconfig files
        if let configPath = configFiles[config.name] {
            buildSettings = removeConfigFileSettings(from: buildSettings, configPath: configPath)
        }

        buildSettings += getBuildSettings(settings: settings, config: config)

        return buildSettings
    }

    public func getTargetBuildSettings(target: Target, config: Config) -> BuildSettings {
        var buildSettings = BuildSettings()
        
        // list of supported destination sorted by priority
        let specSupportedDestinations = target.supportedDestinations?.sorted(by: { $0.priority < $1.priority }) ?? []
        
        if options.settingPresets.applyTarget {
            let platform: Platform
            
            if target.platform == .auto,
               let firstDestination = specSupportedDestinations.first,
               let firstDestinationPlatform = Platform(rawValue: firstDestination.rawValue) {
                
                platform = firstDestinationPlatform
            } else {
                platform = target.platform
            }
            
            buildSettings += SettingsPresetFile.platform(platform).getBuildSettings()
            buildSettings += SettingsPresetFile.product(target.type).getBuildSettings()
            buildSettings += SettingsPresetFile.productPlatform(target.type, platform).getBuildSettings()
            
            if target.platform == .auto {
                // this fix is necessary because the platform preset overrides the original value
                buildSettings["SDKROOT"] = .string(Platform.auto.rawValue)
            }
            
            if !specSupportedDestinations.isEmpty {
                var supportedPlatforms: [String] = []
                var targetedDeviceFamily: [String] = []
                
                for supportedDestination in specSupportedDestinations {
                    let supportedPlatformBuildSettings = SettingsPresetFile.supportedDestination(supportedDestination).getBuildSettings()
                    buildSettings += supportedPlatformBuildSettings
                    
                    if let value = supportedPlatformBuildSettings?["SUPPORTED_PLATFORMS"]?.stringValue {
                        supportedPlatforms += value.components(separatedBy: " ")
                    }
                    if let value = supportedPlatformBuildSettings?["TARGETED_DEVICE_FAMILY"]?.stringValue {
                        targetedDeviceFamily += value.components(separatedBy: ",")
                    }
                }
                
                buildSettings["SUPPORTED_PLATFORMS"] = .string(supportedPlatforms.joined(separator: " "))
                buildSettings["TARGETED_DEVICE_FAMILY"] = .string(targetedDeviceFamily.joined(separator: ","))
            }
        }
        
        // apply custom platform version
        if !specSupportedDestinations.isEmpty {
            for supportedDestination in specSupportedDestinations {
                if let platform = Platform(rawValue: supportedDestination.rawValue),
                   let version = target.deploymentTargets?.version(for: platform) ?? target.deploymentTarget {
                    buildSettings[platform.deploymentTargetSetting] = .string(version.deploymentTarget)
                }
            }
        } else if let version = target.deploymentTargets?.version(for: target.platform) ?? target.deploymentTarget {
            buildSettings[target.platform.deploymentTargetSetting] = .string(version.deploymentTarget)
        }

        // Prevent setting presets from overrwriting settings in target xcconfig files
        if let configPath = target.configFiles[config.name] {
            buildSettings = removeConfigFileSettings(from: buildSettings, configPath: configPath)
        }
        // Prevent setting presets from overrwriting settings in project xcconfig files
        if let configPath = configFiles[config.name] {
            buildSettings = removeConfigFileSettings(from: buildSettings, configPath: configPath)
        }

        buildSettings += getBuildSettings(settings: target.settings, config: config)

        return buildSettings
    }

    public func getBuildSettings(settings: Settings, config: Config) -> BuildSettings {
        var buildSettings: BuildSettings = [:]

        for group in settings.groups {
            if let settings = settingGroups[group] {
                buildSettings += getBuildSettings(settings: settings, config: config)
            }
        }

        buildSettings += settings.buildSettings

        for (configVariant, settings) in settings.configSettings {
            let isPartialMatch = config.name.lowercased().contains(configVariant.lowercased())
            if isPartialMatch {
                let exactConfig = getConfig(configVariant)
                let matchesExactlyToOtherConfig = exactConfig != nil && exactConfig?.name != config.name
                if !matchesExactlyToOtherConfig {
                    buildSettings += getBuildSettings(settings: settings, config: config)
                }
            }
        }

        return buildSettings
    }

    // combines all levels of a target's settings: target, target config, project, project config
    public func getCombinedBuildSetting(_ setting: String, target: ProjectTarget, config: Config) -> BuildSetting? {
        if let target = target as? Target,
            let value = getTargetBuildSettings(target: target, config: config)[setting] {
            return value
        }
        if let configFilePath = target.configFiles[config.name],
            let value = loadConfigFileBuildSettings(path: configFilePath)?[setting] {
            return value
        }
        if let value = getProjectBuildSettings(config: config)[setting] {
            return value
        }
        if let configFilePath = configFiles[config.name],
            let value = loadConfigFileBuildSettings(path: configFilePath)?[setting] {
            return value
        }
        return nil
    }

    public func getBoolBuildSetting(_ setting: String, target: ProjectTarget, config: Config) -> Bool? {
        getCombinedBuildSetting(setting, target: target, config: config)?.boolValue
    }

    public func targetHasBuildSetting(_ setting: String, target: Target, config: Config) -> Bool {
        getCombinedBuildSetting(setting, target: target, config: config) != nil
    }

    /// Removes values from build settings if they are defined in an xcconfig file
    private func removeConfigFileSettings(from buildSettings: BuildSettings, configPath: String) -> BuildSettings {
        var buildSettings = buildSettings

        if let configSettings = loadConfigFileBuildSettings(path: configPath) {
            for key in configSettings.keys {
                // FIXME: Catch platform specifier. e.g. LD_RUNPATH_SEARCH_PATHS[sdk=iphone*]
                buildSettings.removeValue(forKey: key)
                buildSettings.removeValue(forKey: key.quoted)
            }
        }

        return buildSettings
    }

    /// Returns cached build settings from a config file
    private func loadConfigFileBuildSettings(path: String) -> BuildSettings? {
        let configFilePath = basePath + path
        if let cached = configFileSettings[configFilePath.string] {
            return cached.value
        } else {
            guard let configFile = try? XCConfig(path: configFilePath) else {
                configFileSettings[configFilePath.string] = .nothing
                return nil
            }
            let settings = configFile.flattenedBuildSettings()
            configFileSettings[configFilePath.string] = .cached(settings)
            return settings
        }
    }
}

private enum Cached<T> {
    case cached(T)
    case nothing

    var value: T? {
        switch self {
        case let .cached(value): return value
        case .nothing: return nil
        }
    }
}

// cached flattened xcconfig file settings
private var configFileSettings: [String: Cached<BuildSettings>] = [:]

// cached setting preset settings
private let settingPresetSettingsLock = NSLock()
private var settingPresetSettings: [String: Cached<BuildSettings>] = [:]

extension SettingsPresetFile {

    public func getBuildSettings() -> BuildSettings? {
        settingPresetSettingsLock.lock()
        defer { settingPresetSettingsLock.unlock() }
        if let cached = settingPresetSettings[path] {
            return cached.value
        }
        // swift-doctor: presets are compiled in (EmbeddedSettingPresets.swift) instead of
        // being looked up next to the executable or in a resource bundle.
        guard let contents = EmbeddedSettingPresets.files[path] else {
            settingPresetSettings[path] = .nothing
            return nil
        }

        guard let dictionary = try? loadYamlDictionary(contents: contents) else {
            print("Error parsing \"\(name)\" settings")
            return nil
        }
        let buildSettings: BuildSettings = dictionary.mapValues { BuildSetting(any: $0) }
        settingPresetSettings[path] = .cached(buildSettings)
        return buildSettings
    }
}
