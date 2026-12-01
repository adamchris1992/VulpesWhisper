import Foundation
import Observation

/// Supported Whisper language option.
struct WhisperLanguage: Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    let badge: String

    var id: String { code }

    static let auto = WhisperLanguage(code: "auto", name: "Auto-Detect", badge: "Auto")

    static let supported: [WhisperLanguage] = [
        .auto,
        WhisperLanguage(code: "en", name: "English", badge: "EN"),
        WhisperLanguage(code: "ja", name: "Japanese", badge: "JA"),
        WhisperLanguage(code: "es", name: "Spanish", badge: "ES"),
        WhisperLanguage(code: "fr", name: "French", badge: "FR"),
        WhisperLanguage(code: "de", name: "German", badge: "DE"),
        WhisperLanguage(code: "zh", name: "Chinese", badge: "ZH"),
        WhisperLanguage(code: "ko", name: "Korean", badge: "KO"),
        WhisperLanguage(code: "pt", name: "Portuguese", badge: "PT"),
        WhisperLanguage(code: "it", name: "Italian", badge: "IT"),
        WhisperLanguage(code: "nl", name: "Dutch", badge: "NL"),
        WhisperLanguage(code: "ru", name: "Russian", badge: "RU")
    ]

    static func language(for code: String) -> WhisperLanguage {
        supported.first(where: { $0.code == code }) ?? .auto
    }
}

/// Persistent user preferences for VulpesWhisper.
@MainActor
@Observable
final class AppSettings {
    private enum Keys {
        static let selectedModelVariant = "vulpes.selectedModelVariant"
        static let selectedLanguage = "vulpes.selectedLanguage"
        static let autoCopyOnStop = "vulpes.autoCopyOnStop"
        static let keepScreenAwake = "vulpes.keepScreenAwake"
        static let retainAudioForHistory = "vulpes.retainAudioForHistory"
        static let vadEnergyThreshold = "vulpes.vadEnergyThreshold"
        static let showDiagnosticHUD = "vulpes.showDiagnosticHUD"
        static let useFileControlMode = "vulpes.useFileControlMode"
    }

    private let defaults: UserDefaults

    var selectedModelVariant: String {
        didSet { defaults.set(selectedModelVariant, forKey: Keys.selectedModelVariant) }
    }

    var selectedLanguage: String {
        didSet { defaults.set(selectedLanguage, forKey: Keys.selectedLanguage) }
    }

    var autoCopyOnStop: Bool {
        didSet { defaults.set(autoCopyOnStop, forKey: Keys.autoCopyOnStop) }
    }

    var keepScreenAwake: Bool {
        didSet { defaults.set(keepScreenAwake, forKey: Keys.keepScreenAwake) }
    }

    var retainAudioForHistory: Bool {
        didSet { defaults.set(retainAudioForHistory, forKey: Keys.retainAudioForHistory) }
    }

    var vadEnergyThreshold: Float {
        didSet { defaults.set(vadEnergyThreshold, forKey: Keys.vadEnergyThreshold) }
    }

    var showDiagnosticHUD: Bool {
        didSet { defaults.set(showDiagnosticHUD, forKey: Keys.showDiagnosticHUD) }
    }

    var useFileControlMode: Bool {
        didSet { defaults.set(useFileControlMode, forKey: Keys.useFileControlMode) }
    }

    var currentLanguage: WhisperLanguage {
        WhisperLanguage.language(for: selectedLanguage)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.selectedModelVariant = defaults.string(forKey: Keys.selectedModelVariant)
            ?? "openai_whisper-large-v3-v20240930_626MB"
        self.selectedLanguage = defaults.string(forKey: Keys.selectedLanguage) ?? "en"
        self.autoCopyOnStop = defaults.object(forKey: Keys.autoCopyOnStop) as? Bool ?? false
        self.keepScreenAwake = defaults.object(forKey: Keys.keepScreenAwake) as? Bool ?? true
        self.retainAudioForHistory = defaults.object(forKey: Keys.retainAudioForHistory) as? Bool ?? true
        let storedThreshold = defaults.object(forKey: Keys.vadEnergyThreshold) as? Float
        self.vadEnergyThreshold = storedThreshold ?? 0.015
        self.showDiagnosticHUD = defaults.object(forKey: Keys.showDiagnosticHUD) as? Bool ?? true
        self.useFileControlMode = defaults.object(forKey: Keys.useFileControlMode) as? Bool ?? false
    }
}
