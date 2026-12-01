import SwiftData
import SwiftUI

@main
struct VulpesWhisperApp: App {
    @State private var settings = AppSettings()
    @State private var modelManager = WhisperModelManager()
    @State private var pipeline = WhisperPipelineActor()
    @State private var liveService: LiveTranscriptionService?
    @State private var fileService: FileTranscriptionService?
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

    var body: some Scene {
        WindowGroup {
            Group {
                if isRunningUnitTests {
                    Color.black
                } else {
                    ContentView(
                        settings: settings,
                        modelManager: modelManager,
                        liveService: resolvedLiveService,
                        fileService: resolvedFileService,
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

    private var resolvedLiveService: LiveTranscriptionService {
        if let liveService { return liveService }
        let service = LiveTranscriptionService(pipeline: pipeline)
        DispatchQueue.main.async {
            self.liveService = service
        }
        return service
    }

    private var resolvedFileService: FileTranscriptionService {
        if let fileService { return fileService }
        let service = FileTranscriptionService(pipeline: pipeline)
        DispatchQueue.main.async {
            self.fileService = service
        }
        return service
    }
}
