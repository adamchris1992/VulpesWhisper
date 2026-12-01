import SwiftData
import SwiftUI

enum AppTab: Hashable {
    case transcribe
    case history
    case settings
}

struct ContentView: View {
    @Query(sort: \VocabularyRule.createdAt) private var vocabularyRules: [VocabularyRule]

    let settings: AppSettings
    let modelManager: WhisperModelManager
    let liveService: LiveTranscriptionService
    let fileService: FileTranscriptionService

    @Binding var pendingImportURL: URL?

    @State private var activeTab: AppTab = .transcribe
    @State private var launchCoordinator = DictationLaunchCoordinator.shared

    var body: some View {
        TabView(selection: $activeTab) {
            Tab("Transcribe", systemImage: "mic.fill", value: .transcribe) {
                TranscribeView(
                    settings: settings,
                    modelManager: modelManager,
                    liveService: liveService,
                    fileService: fileService,
                    activeTab: $activeTab,
                    pendingImportURL: $pendingImportURL
                )
            }

            Tab("History", systemImage: "clock.fill", value: .history) {
                HistoryView()
            }

            Tab("Models", systemImage: "slider.horizontal.3", value: .settings) {
                SettingsView(
                    settings: settings,
                    modelManager: modelManager,
                    onModelSelected: {
                        Task {
                            await liveService.prepareModelIfNeeded(
                                variant: settings.selectedModelVariant,
                                modelManager: modelManager
                            )
                        }
                    }
                )
            }
        }
        .tint(VulpesTheme.accent)
        .preferredColorScheme(.dark)
        .onChange(of: pendingImportURL) { _, newValue in
            if newValue != nil {
                activeTab = .transcribe
            }
        }
        .onChange(of: launchCoordinator.shouldStartDictationOnAppear) { _, triggered in
            guard triggered else { return }
            _ = launchCoordinator.consumeTrigger()
            activeTab = .transcribe
            Task {
                let snapshots = vocabularyRules.map { VocabularyRuleSnapshot(rule: $0) }
                await liveService.startRecording(
                    settings: settings,
                    modelManager: modelManager,
                    vocabularyRules: snapshots
                )
            }
        }
    }
}
