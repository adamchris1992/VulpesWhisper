import AppIntents
import Foundation

/// Coordinates Action Button / Shortcuts launches into live dictation.
@MainActor
@Observable
final class DictationLaunchCoordinator {
    static let shared = DictationLaunchCoordinator()
    var shouldStartDictationOnAppear = false

    private init() {}

    func triggerLiveDictation() {
        shouldStartDictationOnAppear = true
    }

    func consumeTrigger() -> Bool {
        guard shouldStartDictationOnAppear else { return false }
        shouldStartDictationOnAppear = false
        return true
    }
}

/// App Intent enabling iPhone Action Button and Shortcuts to launch VulpesWhisper directly into live dictation.
struct StartLiveDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Live Dictation"
    static let description = IntentDescription("Opens VulpesWhisper and starts 100% on-device live transcription.")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DictationLaunchCoordinator.shared.triggerLiveDictation()
        return .result()
    }
}

/// Registers Shortcuts phrases for VulpesWhisper.
struct VulpesWhisperShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartLiveDictationIntent(),
            phrases: [
                "Start dictation in \(.applicationName)",
                "Transcribe with \(.applicationName)"
            ],
            shortTitle: "Live Dictation",
            systemImageName: "mic.fill"
        )
    }
}
