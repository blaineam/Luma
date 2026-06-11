//
//  SettingsIntents.swift
//  Luma
//
//  Get/Set intents over a curated list of Luma settings.
//  Only non-sensitive preferences are exposed; there are no secrets
//  in Luma's settings, and none may ever be added to this enum.
//

import AppIntents
import Foundation

enum LumaSettingOption: String, AppEnum {
    case defaultIntensity
    case updateOriginals

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Luma Setting")
    static let caseDisplayRepresentations: [LumaSettingOption: DisplayRepresentation] = [
        .defaultIntensity: "Default Intensity",
        .updateOriginals: "Update Original Photos",
    ]
}

enum SettingIntentError: Error, CustomLocalizedStringResourceConvertible {
    case invalidIntensity(String)
    case invalidBool(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .invalidIntensity(let value):
            return "\"\(value)\" isn't a valid intensity. Use a number from 0 to 100."
        case .invalidBool(let value):
            return "\"\(value)\" isn't a valid value. Use on/off, true/false, or yes/no."
        }
    }
}

struct GetLumaSettingIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Setting"
    static let description = IntentDescription(
        "Reads one of Luma's settings.",
        categoryName: "Settings",
        resultValueName: "Setting Value"
    )

    @Parameter(title: "Setting")
    var setting: LumaSettingOption

    static var parameterSummary: some ParameterSummary {
        Summary("Get \(\.$setting)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        switch setting {
        case .defaultIntensity:
            return .result(value: String(format: "%.0f", LumaSettings.defaultIntensity))
        case .updateOriginals:
            return .result(value: LumaSettings.updateOriginals ? "on" : "off")
        }
    }
}

struct SetLumaSettingIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Setting"
    static let description = IntentDescription(
        "Changes one of Luma's settings.",
        categoryName: "Settings"
    )

    @Parameter(title: "Setting")
    var setting: LumaSettingOption

    @Parameter(title: "Value", description: "For Default Intensity: 0–100. For Update Original Photos: on/off.")
    var value: String

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$setting) to \(\.$value)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch setting {
        case .defaultIntensity:
            guard let number = Double(trimmed), number.isFinite, (0...100).contains(number) else {
                throw SettingIntentError.invalidIntensity(value)
            }
            LumaSettings.defaultIntensity = number
            return .result(value: String(format: "%.0f", LumaSettings.defaultIntensity))
        case .updateOriginals:
            switch trimmed {
            case "on", "true", "yes", "1":
                LumaSettings.updateOriginals = true
            case "off", "false", "no", "0":
                LumaSettings.updateOriginals = false
            default:
                throw SettingIntentError.invalidBool(value)
            }
            return .result(value: LumaSettings.updateOriginals ? "on" : "off")
        }
    }
}
