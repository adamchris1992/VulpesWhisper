import Foundation
@preconcurrency import WhisperKit

/// Sendable snapshot of live streaming transcription state emitted to the UI.
struct StreamStateSnapshot: Sendable {
    let confirmedSegments: [TranscriptSegment]
    let unconfirmedSegments: [TranscriptSegment]
    let currentText: String
    let isRecording: Bool
}

/// Sendable result returned when file transcription completes.
struct FileTranscriptionOutput: Sendable {
    let text: String
    let segments: [TranscriptSegment]
    let detectedLanguage: String
    let duration: TimeInterval
}

enum WhisperPipelineError: LocalizedError, Sendable {
    case modelNotDownloaded(String)
    case tokenizerUnavailable
    case alreadyStreaming
    case emptyOutput

    var errorDescription: String? {
        switch self {
        case .modelNotDownloaded(let variant):
            return "Model '\(variant)' is not downloaded yet. Download it in Models & Settings first."
        case .tokenizerUnavailable:
            return "WhisperKit tokenizer failed to initialize for this model."
        case .alreadyStreaming:
            return "A live transcription session is already active."
        case .emptyOutput:
            return "No speech was detected in the audio."
        }
    }
}

private final class WhisperKitBox: @unchecked Sendable {
    let instance: WhisperKit
    init(_ instance: WhisperKit) {
        self.instance = instance
    }
}

/// Actor isolating all WhisperKit pipeline state, model loading, streaming, and incremental file inference.
actor WhisperPipelineActor {
    private var whisperKitBox: WhisperKitBox?
    private var loadedVariant: String?
    private var streamTranscriber: AudioStreamTranscriber?

    var currentLoadedVariant: String? {
        loadedVariant
    }

    /// Ensures the requested local model is loaded and ready for inference.
    func prepareModel(variant: String, localFolderURL: URL?) async throws {
        if loadedVariant == variant, whisperKitBox != nil {
            return
        }

        // Release previous pipeline before loading a new model to stay within iOS memory budgets.
        whisperKitBox = nil
        loadedVariant = nil

        guard let localFolderURL else {
            throw WhisperPipelineError.modelNotDownloaded(variant)
        }

        let box = try await Self.createPipelineBox(variant: variant, localFolderURL: localFolderURL)
        self.whisperKitBox = box
        self.loadedVariant = variant
    }

    private nonisolated static func createPipelineBox(
        variant: String,
        localFolderURL: URL
    ) async throws -> WhisperKitBox {
        let config = await WhisperKitConfig(
            model: variant,
            downloadBase: WhisperModelManager.modelsBaseURL,
            modelRepo: WhisperModelSpec.defaultRepo,
            modelFolder: localFolderURL.path,
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: true
        )
        let pipe = try await WhisperKit(config)
        return WhisperKitBox(pipe)
    }

    func unloadModel() {
        whisperKitBox = nil
        loadedVariant = nil
    }

    /// Starts live microphone streaming via `AudioStreamTranscriber`.
    func startLiveStream(
        languageCode: String,
        silenceThreshold: Float,
        onStateChange: @escaping @Sendable (StreamStateSnapshot) -> Void
    ) async throws {
        guard streamTranscriber == nil else {
            throw WhisperPipelineError.alreadyStreaming
        }
        guard let pipe = whisperKitBox?.instance else {
            throw WhisperPipelineError.modelNotDownloaded(loadedVariant ?? "unknown")
        }
        guard let tokenizer = pipe.tokenizer else {
            throw WhisperPipelineError.tokenizerUnavailable
        }

        let explicitLanguage = languageCode == "auto" ? nil : languageCode
        var decodingOptions = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: explicitLanguage,
            temperature: 0.0,
            temperatureFallbackCount: 0,
            sampleLength: 128,
            usePrefillPrompt: explicitLanguage != nil,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: false,
            suppressBlank: true,
            concurrentWorkerCount: 1
        )
        decodingOptions.noSpeechThreshold = 0.6
        decodingOptions.logProbThreshold = -1.0
        decodingOptions.compressionRatioThreshold = 2.4

        let transcriber = AudioStreamTranscriber(
            audioEncoder: pipe.audioEncoder,
            featureExtractor: pipe.featureExtractor,
            segmentSeeker: pipe.segmentSeeker,
            textDecoder: pipe.textDecoder,
            tokenizer: tokenizer,
            audioProcessor: pipe.audioProcessor,
            decodingOptions: decodingOptions,
            requiredSegmentsForConfirmation: 2,
            silenceThreshold: silenceThreshold,
            useVAD: true
        ) { _, newState in
            let confirmed = Self.mapSegments(newState.confirmedSegments)
            let unconfirmed = Self.mapSegments(newState.unconfirmedSegments)
            let snapshot = StreamStateSnapshot(
                confirmedSegments: confirmed,
                unconfirmedSegments: unconfirmed,
                currentText: newState.currentText,
                isRecording: newState.isRecording
            )
            onStateChange(snapshot)
        }

        self.streamTranscriber = transcriber
        try await transcriber.startStreamTranscription()
    }

    func stopLiveStream() async {
        await streamTranscriber?.stopStreamTranscription()
        streamTranscriber = nil
    }

    /// Reads the latest relative audio energy values (0.0...1.0) from `AudioProcessor` for UI metering.
    func latestAudioEnergyLevels(count: Int = 24) -> [Float] {
        guard let pipe = whisperKitBox?.instance else { return Array(repeating: 0, count: count) }
        let energies = pipe.audioProcessor.relativeEnergy
        if energies.isEmpty {
            return Array(repeating: 0, count: count)
        }
        let suffix = Array(energies.suffix(count))
        if suffix.count < count {
            return Array(repeating: 0, count: count - suffix.count) + suffix
        }
        return suffix
    }

    /// Transcribes a local audio/video file using bounded-memory incremental loading.
    func transcribeFile(
        audioPath: String,
        languageCode: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> FileTranscriptionOutput {
        guard let pipe = whisperKitBox?.instance else {
            throw WhisperPipelineError.modelNotDownloaded(loadedVariant ?? "unknown")
        }

        let decodeOptions = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: languageCode == "auto" ? nil : languageCode,
            temperature: 0.0,
            temperatureFallbackCount: 3,
            usePrefillPrompt: true,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: true,
            chunkingStrategy: .vad
        )

        let audioInputOptions = AudioInputOptions(
            audioLoadingMode: .incremental
        )

        let results: [TranscriptionResult] = try await pipe.transcribe(
            audioPath: audioPath,
            audioInputOptions: audioInputOptions,
            decodeOptions: decodeOptions,
            callback: { progress in
                onProgress(Double(progress.timings.pipelineStart > 0 ? 0.5 : 0.1))
                return true
            }
        )

        let mappedSegments = results.flatMap { Self.mapSegments($0.segments) }
        let fullText = mappedSegments
            .map { $0.text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let fallbackText = results
            .map { (result: TranscriptionResult) -> String in result.text }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)

        let finalText = fullText.isEmpty ? fallbackText : fullText
        let detectedLanguage = results.first?.language ?? (languageCode == "auto" ? "en" : languageCode)
        let totalDuration = TimeInterval(mappedSegments.last?.endTime ?? 0)

        return FileTranscriptionOutput(
            text: finalText,
            segments: mappedSegments,
            detectedLanguage: detectedLanguage,
            duration: totalDuration
        )
    }

    private static func mapSegments(_ source: [TranscriptionSegment]) -> [TranscriptSegment] {
        source.map { seg in
            let mappedWords: [WordTimestamp]? = seg.words?.map { w in
                WordTimestamp(
                    word: w.word,
                    start: TimeInterval(w.start),
                    end: TimeInterval(w.end),
                    probability: w.probability
                )
            }
            return TranscriptSegment(
                startTime: TimeInterval(seg.start),
                endTime: TimeInterval(seg.end),
                text: seg.text,
                words: mappedWords
            )
        }
    }
}
