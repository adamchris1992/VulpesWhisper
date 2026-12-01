import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Main live dictation & file import screen.
struct TranscribeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VocabularyRule.createdAt) private var vocabularyRules: [VocabularyRule]

    let settings: AppSettings
    let modelManager: WhisperModelManager
    let liveService: LiveTranscriptionService
    let fileService: FileTranscriptionService

    @Binding var activeTab: AppTab
    @Binding var pendingImportURL: URL?

    @State private var isShowingFileImporter = false
    @State private var isShowingModelPicker = false
    @State private var exportPayload: ExportPayload?
    @State private var showCopiedToast = false
    @State private var importedRecordText: String = ""
    @State private var importedRecordSegments: [TranscriptSegment] = []
    @State private var importedRecordTitle: String = "Transcript"
    @State private var importedRecordDuration: TimeInterval = 0

    private static let supportedImportTypes: [UTType] = [
        .audio,
        .movie,
        .mpeg4Audio,
        .mp3,
        .wav,
        UTType(filenameExtension: "flac") ?? .audio,
        .mpeg4Movie,
        .quickTimeMovie
    ]

    private var displayedConfirmedText: String {
        liveService.isRecording || !liveService.confirmedText.isEmpty
            ? liveService.confirmedText
            : importedRecordText
    }

    private var displayedHypothesisText: String {
        liveService.hypothesisText
    }

    private var hasAnyTranscriptText: Bool {
        !displayedConfirmedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !displayedHypothesisText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            VulpesTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topModelPill
                    .padding(.top, 10)
                    .padding(.horizontal, 16)

                if settings.showDiagnosticHUD {
                    diagnosticHUD
                        .padding(.top, 8)
                        .padding(.horizontal, 16)
                }

                transcriptStage
                    .padding(.horizontal, 16)
                    .padding(.top, 14)

                if hasAnyTranscriptText && !liveService.isRecording && !fileService.isTranscribing {
                    quickActionBar
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                bottomDock
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 16)
            }

            if showCopiedToast {
                VStack {
                    ToastBanner(message: "Copied to Clipboard", systemImage: "checkmark.circle.fill")
                        .padding(.top, 64)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .task {
            await liveService.prepareModelIfNeeded(
                variant: settings.selectedModelVariant,
                modelManager: modelManager
            )
        }
        .onChange(of: pendingImportURL) { _, newURL in
            guard let newURL else { return }
            pendingImportURL = nil
            Task {
                await runFileImport(url: newURL, sourceType: .shareExtension)
            }
        }
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: Self.supportedImportTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task {
                    await runFileImport(url: url, sourceType: .file)
                }
            case .failure:
                break
            }
        }
        .sheet(isPresented: $isShowingModelPicker) {
            ModelQuickSelectorSheet(
                settings: settings,
                modelManager: modelManager,
                onSelectModel: {
                    Task {
                        await liveService.prepareModelIfNeeded(
                            variant: settings.selectedModelVariant,
                            modelManager: modelManager
                        )
                    }
                },
                onOpenSettings: {
                    isShowingModelPicker = false
                    activeTab = .settings
                }
            )
            .presentationDetents([.medium])
        }
        .sheet(item: Binding(
            get: { exportPayload.map { IdentifiablePayload(payload: $0) } },
            set: { exportPayload = $0?.payload }
        )) { wrapper in
            ExportSheetView(payload: wrapper.payload)
        }
    }

    // MARK: - Top Pill

    private var topModelPill: some View {
        HStack {
            Button {
                isShowingModelPicker = true
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(readinessDotColor)
                        .frame(width: 8, height: 8)

                    Text(WhisperModelSpec.spec(for: settings.selectedModelVariant).shortName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(VulpesTheme.textPrimary)

                    Text("•")
                        .foregroundStyle(VulpesTheme.textMuted)

                    Text(settings.currentLanguage.badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(VulpesTheme.accentHighlight)

                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(VulpesTheme.textMuted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule(style: .continuous)
                        .fill(VulpesTheme.pill)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(VulpesTheme.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            Spacer()

            if liveService.isRecording {
                HStack(spacing: 6) {
                    Circle()
                        .fill(VulpesTheme.accent)
                        .frame(width: 7, height: 7)
                    Text(ExportService.formatClockTime(liveService.elapsedTime))
                        .font(.subheadline.monospacedDigit().weight(.medium))
                        .foregroundStyle(VulpesTheme.textPrimary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(VulpesTheme.card))
                .overlay(Capsule().strokeBorder(VulpesTheme.border, lineWidth: 1))
            }
        }
    }

    private var readinessDotColor: Color {
        switch liveService.readiness {
        case .ready:
            return VulpesTheme.statusReady
        case .loadingModel:
            return VulpesTheme.statusWarning
        case .idle, .failed:
            return modelManager.isDownloaded(settings.selectedModelVariant)
                ? VulpesTheme.statusWarning
                : VulpesTheme.statusError
        }
    }

    // MARK: - Center Stage

    private var transcriptStage: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if fileService.isTranscribing {
                        fileProgressCard
                    }

                    if let error = liveService.errorMessage ?? fileService.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(VulpesTheme.statusWarning)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(VulpesTheme.textSecondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .vulpesCard(cornerRadius: 12)
                    }

                    if !hasAnyTranscriptText && !fileService.isTranscribing {
                        emptyStagePlaceholder
                    } else {
                        transcriptAttributedView
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("TRANSCRIPT_BOTTOM")
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .vulpesCard(cornerRadius: 20)
            .onChange(of: liveService.fullText) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("TRANSCRIPT_BOTTOM", anchor: .bottom)
                }
            }
        }
    }

    private var emptyStagePlaceholder: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 80)
            Image(systemName: "waveform")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(VulpesTheme.accent.opacity(0.8))

            Text("Ready for On-Device Transcription")
                .font(.headline)
                .foregroundStyle(VulpesTheme.textPrimary)

            Text("Tap Record to stream live speech or import an audio/video file. Zero cloud, zero accounts.")
                .font(.subheadline)
                .foregroundStyle(VulpesTheme.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            if !modelManager.isDownloaded(settings.selectedModelVariant) {
                Button {
                    activeTab = .settings
                } label: {
                    Text("Download Whisper Model")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(VulpesTheme.accent))
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 40)
        }
        .frame(maxWidth: .infinity)
    }

    private var transcriptAttributedView: some View {
        Group {
            let confirmed = displayedConfirmedText.trimmingCharacters(in: .whitespacesAndNewlines)
            let hypothesis = displayedHypothesisText.trimmingCharacters(in: .whitespacesAndNewlines)

            if confirmed.isEmpty && !hypothesis.isEmpty {
                Text(hypothesis)
                    .font(.system(size: 20, weight: .regular, design: .rounded))
                    .foregroundStyle(VulpesTheme.textMuted)
                    .lineSpacing(6)
            } else if !confirmed.isEmpty && hypothesis.isEmpty {
                Text(confirmed)
                    .font(.system(size: 20, weight: .regular, design: .rounded))
                    .foregroundStyle(VulpesTheme.textPrimary)
                    .lineSpacing(6)
            } else {
                (Text(confirmed + " ")
                    .foregroundColor(VulpesTheme.textPrimary)
                + Text(hypothesis)
                    .foregroundColor(VulpesTheme.textMuted))
                    .font(.system(size: 20, weight: .regular, design: .rounded))
                    .lineSpacing(6)
            }
        }
    }

    private var fileProgressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(fileService.currentFilename ?? "Importing Media")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(VulpesTheme.textPrimary)
                        .lineLimit(1)
                    Text(fileService.statusMessage)
                        .font(.caption)
                        .foregroundStyle(VulpesTheme.textMuted)
                }
                Spacer()
                Text("\(Int(fileService.progress * 100))%")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(VulpesTheme.accent)
            }

            ProgressView(value: fileService.progress)
                .tint(VulpesTheme.accent)

            HStack {
                Spacer()
                Button("Cancel") {
                    fileService.cancel()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(VulpesTheme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(VulpesTheme.pill))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(VulpesTheme.pill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(VulpesTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Quick Action Bar

    private var quickActionBar: some View {
        HStack(spacing: 10) {
            Button {
                let textToCopy = [displayedConfirmedText, displayedHypothesisText]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                ExportService.copyToClipboard(textToCopy)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(duration: 0.25)) {
                    showCopiedToast = true
                }
                Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    withAnimation(.easeOut(duration: 0.25)) {
                        showCopiedToast = false
                    }
                }
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(VulpesTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(VulpesTheme.pill))
                    .overlay(Capsule().strokeBorder(VulpesTheme.border, lineWidth: 1))
            }

            Button {
                let segments = liveService.allSegments.isEmpty ? importedRecordSegments : liveService.allSegments
                let text = [displayedConfirmedText, displayedHypothesisText]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                let duration = liveService.elapsedTime > 0 ? liveService.elapsedTime : importedRecordDuration
                exportPayload = ExportPayload(
                    title: importedRecordTitle,
                    duration: duration,
                    modelUsed: WhisperModelSpec.spec(for: settings.selectedModelVariant).shortName,
                    language: settings.selectedLanguage,
                    text: text,
                    segments: segments
                )
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(VulpesTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(VulpesTheme.pill))
                    .overlay(Capsule().strokeBorder(VulpesTheme.border, lineWidth: 1))
            }

            Spacer()

            Button {
                liveService.clearTranscript()
                importedRecordText = ""
                importedRecordSegments = []
                importedRecordDuration = 0
                importedRecordTitle = "Transcript"
            } label: {
                Label("Clear", systemImage: "trash")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(VulpesTheme.textMuted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(VulpesTheme.card))
                    .overlay(Capsule().strokeBorder(VulpesTheme.border, lineWidth: 1))
            }
        }
    }

    // MARK: - Bottom Dock

    private var bottomDock: some View {
        VStack(spacing: 16) {
            AudioWaveformView(levels: liveService.audioLevels, isActive: liveService.isRecording)

            HStack(spacing: 32) {
                Button {
                    isShowingFileImporter = true
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "doc.badge.plus")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(VulpesTheme.textPrimary)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(VulpesTheme.pill))
                            .overlay(Circle().strokeBorder(VulpesTheme.border, lineWidth: 1))
                        Text("Import")
                            .font(.caption2)
                            .foregroundStyle(VulpesTheme.textMuted)
                    }
                }
                .disabled(liveService.isRecording || fileService.isTranscribing)
                .opacity(liveService.isRecording || fileService.isTranscribing ? 0.4 : 1.0)

                recordButton

                Color.clear
                    .frame(width: 48, height: 48)
            }
        }
    }

    private var recordButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            Task {
                if liveService.isRecording {
                    if let record = await liveService.stopRecording(settings: settings) {
                        modelContext.insert(record)
                        try? modelContext.save()
                        importedRecordTitle = record.title
                        importedRecordDuration = record.duration
                    }
                } else {
                    importedRecordText = ""
                    importedRecordSegments = []
                    let snapshots = vocabularyRules.map { VocabularyRuleSnapshot(rule: $0) }
                    await liveService.startRecording(
                        settings: settings,
                        modelManager: modelManager,
                        vocabularyRules: snapshots
                    )
                }
            }
        } label: {
            ZStack {
                Circle()
                    .fill(VulpesTheme.accent.opacity(liveService.isRecording ? 0.22 : 0.14))
                    .frame(width: 84, height: 84)
                    .scaleEffect(liveService.isRecording ? 1.12 : 1.0)
                    .animation(
                        liveService.isRecording
                            ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                            : .spring(response: 0.35, dampingFraction: 0.7),
                        value: liveService.isRecording
                    )

                Circle()
                    .fill(VulpesTheme.accent)
                    .frame(width: 68, height: 68)

                if liveService.isStartingRecording || liveService.isProcessingControlFile {
                    ProgressView()
                        .tint(.black)
                        .scaleEffect(1.1)
                } else if liveService.isRecording {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.black)
                        .frame(width: 24, height: 24)
                } else {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.black)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.72), value: liveService.isRecording)
        }
        .disabled(fileService.isTranscribing || liveService.isStartingRecording || liveService.isProcessingControlFile)
    }

    private var diagnosticHUD: some View {
        let t = liveService.telemetry
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(settings.useFileControlMode ? "CTRL: FILE" : "MODE: STREAM")
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(VulpesTheme.accent)
                Spacer()
                Text(String(format: "Load: %.1fs • Cfg: %.1fs", t.modelLoadSeconds, t.configInitSeconds))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(VulpesTheme.textSecondary)
            }
            HStack {
                Text(String(format: "%.0f Hz • %dch • %@", t.sessionSampleRate, t.sessionInputChannels, t.sessionRouteSummary))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(VulpesTheme.textMuted)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "RMS %.4f • %d", t.rmsLevel, t.sampleCount))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(VulpesTheme.textMuted)
            }
            if let wavURL = t.lastWAVPath {
                HStack {
                    ShareLink(item: wavURL) {
                        Label("Share Captured WAV", systemImage: "waveform.path.ecg")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(VulpesTheme.accentHighlight)
                    }
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .vulpesCard(cornerRadius: 12)
    }

    private func runFileImport(url: URL, sourceType: TranscriptSourceType) async {
        let snapshots = vocabularyRules.map { VocabularyRuleSnapshot(rule: $0) }
        if let record = await fileService.transcribeFile(
            url: url,
            sourceType: sourceType,
            settings: settings,
            modelManager: modelManager,
            vocabularyRules: snapshots
        ) {
            modelContext.insert(record)
            try? modelContext.save()
            liveService.clearTranscript()
            importedRecordText = record.text
            importedRecordSegments = record.segments
            importedRecordTitle = record.title
            importedRecordDuration = record.duration
        }
    }
}

private struct IdentifiablePayload: Identifiable {
    let id = UUID()
    let payload: ExportPayload
}

private struct ModelQuickSelectorSheet: View {
    @Bindable var settings: AppSettings
    let modelManager: WhisperModelManager
    let onSelectModel: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                VulpesTheme.canvas.ignoresSafeArea()

                List {
                    Section("On-Device Model") {
                        ForEach(WhisperModelSpec.curated) { spec in
                            let downloaded = modelManager.isDownloaded(spec.id)
                            Button {
                                guard downloaded else {
                                    onOpenSettings()
                                    return
                                }
                                settings.selectedModelVariant = spec.id
                                onSelectModel()
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(spec.displayName)
                                            .foregroundStyle(VulpesTheme.textPrimary)
                                        Text(downloaded ? spec.deviceTag : "Not downloaded • Tap to manage")
                                            .font(.caption)
                                            .foregroundStyle(downloaded ? VulpesTheme.textMuted : VulpesTheme.accentHighlight)
                                    }
                                    Spacer()
                                    if settings.selectedModelVariant == spec.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(VulpesTheme.accent)
                                    }
                                }
                            }
                            .listRowBackground(VulpesTheme.card)
                        }
                    }

                    Section("Language") {
                        Picker("Transcription Language", selection: $settings.selectedLanguage) {
                            ForEach(WhisperLanguage.supported) { lang in
                                Text("\(lang.name) (\(lang.badge))").tag(lang.code)
                            }
                        }
                        .listRowBackground(VulpesTheme.card)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Model & Language")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(VulpesTheme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
