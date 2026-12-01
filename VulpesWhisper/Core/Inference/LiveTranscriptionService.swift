import AVFoundation
import Foundation
import Observation
import UIKit

/// Coordinates live microphone streaming, energy metering, VAD gating, and confirmed/hypothesis UI state.
@MainActor
@Observable
final class LiveTranscriptionService {
    enum ReadinessState: Equatable {
        case idle
        case loadingModel
        case ready
        case failed(String)
    }

    private(set) var readiness: ReadinessState = .idle
    private(set) var isStartingRecording = false
    private(set) var isRecording = false
    private(set) var confirmedText = ""
    private(set) var hypothesisText = ""
    private(set) var confirmedSegments: [TranscriptSegment] = []
    private(set) var unconfirmedSegments: [TranscriptSegment] = []
    private(set) var audioLevels: [Float] = Array(repeating: 0.05, count: 28)
    private(set) var elapsedTime: TimeInterval = 0
    private(set) var errorMessage: String?

    private let pipeline: WhisperPipelineActor
    private let sessionManager = AudioSessionManager()
    private var prepareTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private var recordingStartDate: Date?
    private var activeRules: [VocabularyRuleSnapshot] = []

    var fullText: String {
        let combined = [confirmedText, hypothesisText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return combined
    }

    var allSegments: [TranscriptSegment] {
        confirmedSegments + unconfirmedSegments
    }

    init(pipeline: WhisperPipelineActor) {
        self.pipeline = pipeline
    }

    func prepareModelIfNeeded(
        variant: String,
        modelManager: WhisperModelManager
    ) async {
        if let existing = prepareTask {
            await existing.value
            return
        }
        guard modelManager.isDownloaded(variant) else {
            readiness = .failed("Model not downloaded")
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            self.readiness = .loadingModel
            do {
                try await self.pipeline.prepareModel(
                    variant: variant,
                    localFolderURL: modelManager.localFolderURL(for: variant)
                )
                self.readiness = .ready
            } catch {
                self.readiness = .failed(error.localizedDescription)
            }
        }
        prepareTask = task
        await task.value
        prepareTask = nil
    }

    func startRecording(
        settings: AppSettings,
        modelManager: WhisperModelManager,
        vocabularyRules: [VocabularyRuleSnapshot]
    ) async {
        guard !isRecording, !isStartingRecording else { return }
        isStartingRecording = true
        defer { isStartingRecording = false }

        errorMessage = nil
        activeRules = vocabularyRules

        let granted = await sessionManager.requestMicrophonePermission()
        guard granted else {
            errorMessage = "Microphone permission is required for live transcription. Enable it in Settings."
            return
        }

        if readiness != .ready {
            await prepareModelIfNeeded(variant: settings.selectedModelVariant, modelManager: modelManager)
        }
        guard readiness == .ready else {
            if case .failed(let reason) = readiness {
                errorMessage = reason
            } else {
                errorMessage = "Please download or select an on-device Whisper model first."
            }
            return
        }

        do {
            try sessionManager.configureForLiveRecording()
        } catch {
            errorMessage = "Audio session error: \(error.localizedDescription)"
            return
        }

        observeAudioSessionEvents()

        if settings.keepScreenAwake {
            UIApplication.shared.isIdleTimerDisabled = true
        }

        confirmedText = ""
        hypothesisText = ""
        confirmedSegments = []
        unconfirmedSegments = []
        elapsedTime = 0
        recordingStartDate = Date()
        isRecording = true

        startMeteringLoop(silenceThreshold: settings.vadEnergyThreshold)

        let languageCode = settings.selectedLanguage
        let silenceThreshold: Float = 0.22
        let pipelineRef = pipeline

        streamTask = Task { @MainActor [weak self] in
            guard let service = self else { return }
            do {
                try await pipelineRef.startLiveStream(
                    languageCode: languageCode,
                    silenceThreshold: silenceThreshold
                ) { [weak service] snapshot in
                    Task { @MainActor in
                        service?.applyStreamSnapshot(snapshot)
                    }
                }
            } catch is CancellationError {
                // Normal stop
            } catch {
                service.errorMessage = error.localizedDescription
                service.isRecording = false
            }
        }
    }

    func stopRecording(settings: AppSettings) async -> TranscriptRecord? {
        guard isRecording else { return nil }
        isRecording = false

        meterTask?.cancel()
        meterTask = nil
        streamTask?.cancel()
        streamTask = nil

        await pipeline.stopLiveStream()
        sessionManager.stopObserving()
        sessionManager.deactivate()
        UIApplication.shared.isIdleTimerDisabled = false

        let duration = recordingStartDate.map { Date().timeIntervalSince($0) } ?? elapsedTime
        recordingStartDate = nil

        // Promote any remaining unconfirmed text into confirmed on stop.
        let finalSegments = VocabularyProcessor.apply(to: allSegments, rules: activeRules)
        let finalRawText = fullText
        let finalText = VocabularyProcessor.apply(to: finalRawText, rules: activeRules)

        confirmedSegments = finalSegments
        unconfirmedSegments = []
        confirmedText = finalText
        hypothesisText = ""
        audioLevels = Array(repeating: 0.05, count: 28)

        guard !finalText.isEmpty else { return nil }

        if settings.autoCopyOnStop {
            ExportService.copyToClipboard(finalText)
        }

        let previewTitle = Self.makeTitle(from: finalText)
        return TranscriptRecord(
            title: previewTitle,
            text: finalText,
            segments: finalSegments,
            duration: duration,
            sourceType: .live,
            modelUsed: WhisperModelSpec.spec(for: settings.selectedModelVariant).shortName,
            language: settings.selectedLanguage
        )
    }

    func clearTranscript() {
        guard !isRecording else { return }
        confirmedText = ""
        hypothesisText = ""
        confirmedSegments = []
        unconfirmedSegments = []
        elapsedTime = 0
        errorMessage = nil
    }

    private func applyStreamSnapshot(_ snapshot: StreamStateSnapshot) {
        guard isRecording else { return }
        let filteredConfirmed = Self.filterHallucinations(snapshot.confirmedSegments)
        let filteredUnconfirmed = Self.filterHallucinations(snapshot.unconfirmedSegments)
        let processedConfirmed = VocabularyProcessor.apply(to: filteredConfirmed, rules: activeRules)
        let processedUnconfirmed = VocabularyProcessor.apply(to: filteredUnconfirmed, rules: activeRules)

        confirmedSegments = processedConfirmed
        unconfirmedSegments = processedUnconfirmed

        confirmedText = processedConfirmed
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        hypothesisText = processedUnconfirmed
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func startMeteringLoop(silenceThreshold: Float) {
        meterTask?.cancel()
        meterTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isRecording else { break }
                if let start = self.recordingStartDate {
                    self.elapsedTime = Date().timeIntervalSince(start)
                }
                let rawLevels = await self.pipeline.latestAudioEnergyLevels(count: 28)
                // Gate near-silence to keep the visualizer calm during pauses.
                self.audioLevels = rawLevels.map { level in
                    level < silenceThreshold ? 0.06 : min(1.0, max(0.08, level * 1.4))
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }

    private func observeAudioSessionEvents() {
        sessionManager.startObserving { [weak self] event in
            guard let self else { return }
            switch event {
            case .interruptionBegan:
                self.errorMessage = "Audio interrupted by system."
            case .interruptionEnded(let shouldResume):
                if shouldResume {
                    try? self.sessionManager.configureForLiveRecording()
                    self.errorMessage = nil
                }
            case .routeChanged:
                if self.isRecording {
                    try? self.sessionManager.configureForLiveRecording()
                }
            }
        }
    }

    private static func filterHallucinations(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        let knownHallucinations: Set<String> = [
            "thank you.",
            "thank you",
            "thanks for watching.",
            "thanks for watching!",
            "you",
            "[blank_audio]"
        ]
        return segments.filter { segment in
            let normalized = segment.text
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return !normalized.isEmpty && !knownHallucinations.contains(normalized)
        }
    }

    private static func makeTitle(from text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace }).prefix(7)
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? "Live Recording" : joined
    }
}
