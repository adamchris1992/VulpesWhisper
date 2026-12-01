import SwiftData
import SwiftUI

@main
struct VulpesWhisperApp: App {
    @State private var settings: AppSettings
    @State private var modelManager: WhisperModelManager
    @State private var liveService: LiveTranscriptionService
    @State private var fileService: FileTranscriptionService
    @State private var pendingImportURL: URL?

    private let isRunningUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            TranscriptRecord.self,
            VocabularyRule.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("Could not create SwiftData ModelContainer: \(error)")
        }
    }()

    init() {
        let pipeline = WhisperPipelineActor()
        _settings = State(initialValue: AppSettings())
        _modelManager = State(initialValue: WhisperModelManager())
        _liveService = State(initialValue: LiveTranscriptionService(pipeline: pipeline))
        _fileService = State(initialValue: FileTranscriptionService(pipeline: pipeline))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if isRunningUnitTests {
                    Color.black
                } else {
                    ContentView(
                        settings: settings,
                        modelManager: modelManager,
                        liveService: liveService,
                        fileService: fileService,
                        pendingImportURL: $pendingImportURL
                    )
                    .onOpenURL { url in
                        if let importedFile = SharedContainer.resolveImportFileURL(from: url) {
                            pendingImportURL = importedFile
                        }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
        .modelContainer(sharedModelContainer)
    }
}
