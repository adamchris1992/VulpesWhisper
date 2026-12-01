import AVFoundation
import Foundation
import Observation
import UIKit

/// Handles importing and incrementally transcribing audio/video files without exceeding iOS memory limits.
@MainActor
@Observable
final class FileTranscriptionService {
    private(set) var isTranscribing = false
    private(set) var progress: Double = 0
    private(set) var currentFilename: String?
    private(set) var statusMessage: String = ""
    private(set) var errorMessage: String?

    private struct FileTranscriptionDraft: Sendable {
        let title: String
        let text: String
        let segments: [TranscriptSegment]
        let duration: TimeInterval
        let sourceType: TranscriptSourceType
        let modelUsed: String
        let language: String
        let retainedAudioFilename: String?
    }

    private let pipeline: WhisperPipelineActor
    private var activeTask: Task<FileTranscriptionDraft?, Never>?

    init(pipeline: WhisperPipelineActor) {
        self.pipeline = pipeline
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        isTranscribing = false
        progress = 0
        statusMessage = "Cancelled"
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func transcribeFile(
        url: URL,
        sourceType: TranscriptSourceType,
        settings: AppSettings,
        modelManager: WhisperModelManager,
        vocabularyRules: [VocabularyRuleSnapshot]
    ) async -> TranscriptRecord? {
        guard !isTranscribing else { return nil }
        errorMessage = nil
        isTranscribing = true
        progress = 0.05
        currentFilename = url.lastPathComponent
        statusMessage = "Preparing \(url.lastPathComponent)..."

        if settings.keepScreenAwake {
            UIApplication.shared.isIdleTimerDisabled = true
        }

        let task = Task<FileTranscriptionDraft?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            defer {
                self.isTranscribing = false
                UIApplication.shared.isIdleTimerDisabled = false
            }

            let accessedSecurityScope = url.startAccessingSecurityScopedResource()
            defer {
                if accessedSecurityScope {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            // Copy to a temporary working path so security-scoped access is never lost mid-stream.
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString)_\(url.lastPathComponent)")
            do {
                if FileManager.default.fileExists(atPath: tempURL.path) {
                    try FileManager.default.removeItem(at: tempURL)
                }
                try FileManager.default.copyItem(at: url, to: tempURL)
            } catch {
                self.errorMessage = "Unable to read file: \(error.localizedDescription)"
                return nil
            }
            defer {
                try? FileManager.default.removeItem(at: tempURL)
            }

            guard modelManager.isDownloaded(settings.selectedModelVariant) else {
                self.errorMessage = "Please download a Whisper model in Models & Settings before transcribing files."
                return nil
            }

            self.statusMessage = "Loading model..."
            self.progress = 0.15

            do {
                try await self.pipeline.prepareModel(
                    variant: settings.selectedModelVariant,
                    localFolderURL: modelManager.localFolderURL(for: settings.selectedModelVariant)
                )

                try Task.checkCancellation()
                self.statusMessage = "Transcribing on-device..."
                self.progress = 0.25

                let output = try await self.pipeline.transcribeFile(
                    audioPath: tempURL.path,
                    languageCode: settings.selectedLanguage
                ) { [weak self] stepProgress in
                    Task { @MainActor [weak self] in
                        guard let self, self.isTranscribing else { return }
                        self.progress = min(0.95, max(self.progress, 0.25 + stepProgress * 0.65))
                    }
                }

                try Task.checkCancellation()
                self.progress = 1.0
                self.statusMessage = "Complete"

                let processedText = VocabularyProcessor.apply(to: output.text, rules: vocabularyRules)
                let processedSegments = VocabularyProcessor.apply(to: output.segments, rules: vocabularyRules)

                let assetDuration = await Self.measureAssetDuration(url: tempURL)
                let finalDuration = assetDuration > 0 ? assetDuration : output.duration

                let retainedFilename = settings.retainAudioForHistory
                    ? SharedContainer.retainAudioFile(from: tempURL)
                    : nil

                let baseTitle = url.deletingPathExtension().lastPathComponent
                return FileTranscriptionDraft(
                    title: baseTitle.isEmpty ? "Imported Transcript" : baseTitle,
                    text: processedText,
                    segments: processedSegments,
                    duration: finalDuration,
                    sourceType: sourceType,
                    modelUsed: WhisperModelSpec.spec(for: settings.selectedModelVariant).shortName,
                    language: output.detectedLanguage,
                    retainedAudioFilename: retainedFilename
                )
            } catch is CancellationError {
                self.statusMessage = "Cancelled"
                return nil
            } catch {
                self.errorMessage = "Transcription failed: \(error.localizedDescription)"
                return nil
            }
        }

        activeTask = task
        let draft = await task.value
        activeTask = nil
        guard let draft else { return nil }
        return TranscriptRecord(
            title: draft.title,
            text: draft.text,
            segments: draft.segments,
            duration: draft.duration,
            sourceType: draft.sourceType,
            modelUsed: draft.modelUsed,
            language: draft.language,
            retainedAudioFilename: draft.retainedAudioFilename
        )
    }

    private static func measureAssetDuration(url: URL) async -> TimeInterval {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return 0 }
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite ? max(0, seconds) : 0
    }
}
