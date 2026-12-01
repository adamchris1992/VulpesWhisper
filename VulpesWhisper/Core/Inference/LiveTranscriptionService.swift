import AVFoundation
import Foundation
import Observation
import UIKit

/// Coordinates live microphone streaming (or non-streaming control recording), telemetry, and UI state.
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
    private(set) var isProcessingControlFile = false
    private(set) var confirmedText = ""
    private(set) var hypothesisText = ""
    private(set) var confirmedSegments: [TranscriptSegment] = []
    private(set) var unconfirmedSegments: [TranscriptSegment] = []
    private(set) var audioLevels: [Float] = Array(repeating: 0.05, count: 28)
    private(set) var elapsedTime: TimeInterval = 0
    private(set) var errorMessage: String?
    private(set) var telemetry = DiagnosticTelemetry()

    private let pipeline: WhisperPipelineActor
    private let sessionManager = AudioSessionManager()
    private var prepareTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private var recordingStartDate: Date?
    private var activeRules: [VocabularyRuleSnapshot] = []
    private var controlRecorder: AVAudioRecorder?
    private var controlRecordingURL: URL?

    var fullText: String {
        [confirmedText, hypothesisText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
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
                let timings = try await self.pipeline.prepareModel(
                    variant: variant,
                    localFolderURL: modelManager.localFolderURL(for: variant)
                )
                self.telemetry.configInitSeconds = timings.configInitSeconds
                self.telemetry.modelLoadSeconds = timings.modelLoadSeconds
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
        guard !isRecording, !isStartingRecording, !isProcessingControlFile else { return }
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

        if settings.keepScreenAwake {
            UIApplication.shared.isIdleTimerDisabled = true
        }

        confirmedText = ""
        hypothesisText = ""
        confirmedSegments = []
        unconfirmedSegments = []
        elapsedTime = 0
        recordingStartDate = Date()

        if settings.useFileControlMode {
            startControlFileRecording()
            return
        }

        // Let WhisperKit's AudioProcessor manage AVAudioSession and AVAudioEngine without competing calls.
        isRecording = true
        startMeteringLoop(isControlMode: false)

        let languageCode = settings.selectedLanguage
        let silenceThreshold: Float = 0.3
        let pipelineRef = pipeline
        let streamStart = CFAbsoluteTimeGetCurrent()

        streamTask = Task { @MainActor [weak self] in
            guard let service = self else { return }
            do {
                service.telemetry.streamStartSeconds = CFAbsoluteTimeGetCurrent() - streamStart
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

        if settings.useFileControlMode, let recorder = controlRecorder, let wavURL = controlRecordingURL {
            recorder.stop()
            controlRecorder = nil
            controlRecordingURL = nil
            sessionManager.deactivate()
            UIApplication.shared.isIdleTimerDisabled = false

            telemetry.lastWAVPath = wavURL
            let duration = recordingStartDate.map { Date().timeIntervalSince($0) } ?? elapsedTime
            recordingStartDate = nil

            isProcessingControlFile = true
            defer { isProcessingControlFile = false }

            do {
                let output = try await pipeline.transcribeFile(
                    audioPath: wavURL.path,
                    languageCode: settings.selectedLanguage,
                    onProgress: { _ in }
                )
                let finalSegments = VocabularyProcessor.apply(to: output.segments, rules: activeRules)
                let finalText = VocabularyProcessor.apply(to: output.text, rules: activeRules)
                confirmedSegments = finalSegments
                unconfirmedSegments = []
                confirmedText = finalText
                hypothesisText = ""
                audioLevels = Array(repeating: 0.05, count: 28)

                guard !finalText.isEmpty else { return nil }
                if settings.autoCopyOnStop {
                    ExportService.copyToClipboard(finalText)
                }
                return TranscriptRecord(
                    title: Self.makeTitle(from: finalText),
                    text: finalText,
                    segments: finalSegments,
                    duration: duration,
                    sourceType: .live,
                    modelUsed: WhisperModelSpec.spec(for: settings.selectedModelVariant).shortName,
                    language: output.detectedLanguage
                )
            } catch {
                errorMessage = "Control transcription failed: \(error.localizedDescription)"
                return nil
            }
        }

        streamTask?.cancel()
        streamTask = nil

        if let dumpedWAV = await pipeline.stopLiveStream() {
            telemetry.lastWAVPath = dumpedWAV
        }
        UIApplication.shared.isIdleTimerDisabled = false

        let duration = recordingStartDate.map { Date().timeIntervalSince($0) } ?? elapsedTime
        recordingStartDate = nil

        let finalSegments = VocabularyProcessor.apply(to: allSegments, rules: activeRules)
        let finalText = VocabularyProcessor.apply(to: fullText, rules: activeRules)

        confirmedSegments = finalSegments
        unconfirmedSegments = []
        confirmedText = finalText
        hypothesisText = ""
        audioLevels = Array(repeating: 0.05, count: 28)

        guard !finalText.isEmpty else { return nil }

        if settings.autoCopyOnStop {
            ExportService.copyToClipboard(finalText)
        }

        return TranscriptRecord(
            title: Self.makeTitle(from: finalText),
            text: finalText,
            segments: finalSegments,
            duration: duration,
            sourceType: .live,
            modelUsed: WhisperModelSpec.spec(for: settings.selectedModelVariant).shortName,
            language: settings.selectedLanguage
        )
    }

    func clearTranscript() {
        guard !isRecording, !isProcessingControlFile else { return }
        confirmedText = ""
        hypothesisText = ""
        confirmedSegments = []
        unconfirmedSegments = []
        elapsedTime = 0
        errorMessage = nil
    }

    private func startControlFileRecording() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)

            let wavURL = AudioDiagnostics.diagnosticAudioDirectory
                .appendingPathComponent("control_capture.wav")
            if FileManager.default.fileExists(atPath: wavURL.path) {
                try FileManager.default.removeItem(at: wavURL)
            }

            let recordSettings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16_000.0,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ]

            let recorder = try AVAudioRecorder(url: wavURL, settings: recordSettings)
            recorder.isMeteringEnabled = true
            recorder.record()
            controlRecorder = recorder
            controlRecordingURL = wavURL
            isRecording = true
            startMeteringLoop(isControlMode: true)
        } catch {
            errorMessage = "Control recorder error: \(error.localizedDescription)"
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func applyStreamSnapshot(_ snapshot: StreamStateSnapshot) {
        guard isRecording else { return }
        let processedConfirmed = VocabularyProcessor.apply(to: snapshot.confirmedSegments, rules: activeRules)
        let processedUnconfirmed = VocabularyProcessor.apply(to: snapshot.unconfirmedSegments, rules: activeRules)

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

    private func startMeteringLoop(isControlMode: Bool) {
        meterTask?.cancel()
        meterTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isRecording else { break }
                if let start = self.recordingStartDate {
                    self.elapsedTime = Date().timeIntervalSince(start)
                }

                let sessionInfo = AudioDiagnostics.currentAudioSessionInfo()
                self.telemetry.sessionSampleRate = sessionInfo.sampleRate
                self.telemetry.sessionInputChannels = sessionInfo.channels
                self.telemetry.sessionRouteSummary = sessionInfo.route

                if isControlMode, let recorder = self.controlRecorder {
                    recorder.updateMeters()
                    let db = recorder.averagePower(forChannel: 0)
                    let linear = max(0.06, min(1.0, pow(10.0, db / 20.0) * 3.0))
                    var shifted = Array(self.audioLevels.dropFirst())
                    shifted.append(linear)
                    self.audioLevels = shifted
                    self.telemetry.rmsLevel = linear
                } else {
                    let metrics = await self.pipeline.latestAudioMetrics(count: 28)
                    self.telemetry.sampleCount = metrics.sampleCount
                    self.telemetry.rmsLevel = metrics.rms
                    self.audioLevels = metrics.levels.map { level in
                        min(1.0, max(0.06, level * 1.3))
                    }
                }

                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }

    private static func makeTitle(from text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace }).prefix(7)
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? "Live Recording" : joined
    }
}
