import SwiftUI
import UIKit

/// Detailed transcript view with interactive segment seeking, audio playback, copy, and export.
struct HistoryDetailView: View {
    let record: TranscriptRecord

    @State private var playback = AudioPlaybackController()
    @State private var isShowingExport = false
    @State private var showCopiedToast = false

    private var retainedAudioURL: URL? {
        SharedContainer.retainedAudioURL(for: record.retainedAudioFilename)
    }

    var body: some View {
        ZStack {
            VulpesTheme.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    metadataCard

                    if playback.isLoaded {
                        playbackControlsCard
                    }

                    if !record.segments.isEmpty {
                        segmentsSection
                    } else {
                        fullTextCard
                    }
                }
                .padding(16)
            }

            if showCopiedToast {
                VStack {
                    ToastBanner(message: "Copied to Clipboard", systemImage: "checkmark.circle.fill")
                        .padding(.top, 16)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .navigationTitle(record.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    ExportService.copyToClipboard(record.text)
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
                    Image(systemName: "doc.on.doc")
                        .foregroundStyle(VulpesTheme.textPrimary)
                }

                Button {
                    isShowingExport = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(VulpesTheme.accent)
                }
            }
        }
        .onAppear {
            if let url = retainedAudioURL {
                playback.load(url: url)
            }
        }
        .onDisappear {
            playback.stop()
        }
        .sheet(isPresented: $isShowingExport) {
            ExportSheetView(payload: ExportPayload(record: record))
        }
    }

    private var metadataCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(record.sourceType.displayName, systemImage: record.sourceType.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(VulpesTheme.accent)
                Spacer()
                Text(record.createdAt, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(VulpesTheme.textMuted)
            }

            HStack(spacing: 14) {
                Label(ExportService.formatClockTime(record.duration), systemImage: "clock")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(VulpesTheme.textSecondary)

                Label(record.modelUsed, systemImage: "cpu")
                    .font(.caption.monospaced())
                    .foregroundStyle(VulpesTheme.textSecondary)

                Label(record.language.uppercased(), systemImage: "globe")
                    .font(.caption.monospaced())
                    .foregroundStyle(VulpesTheme.textSecondary)
            }
        }
        .padding(14)
        .vulpesCard()
    }

    private var playbackControlsCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Button {
                    playback.togglePlayPause()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.headline)
                        .foregroundStyle(.black)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(VulpesTheme.accent))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { playback.currentTime },
                            set: { playback.seek(to: $0, autoPlay: playback.isPlaying) }
                        ),
                        in: 0...max(playback.duration, 0.1)
                    )
                    .tint(VulpesTheme.accent)

                    HStack {
                        Text(ExportService.formatClockTime(playback.currentTime))
                        Spacer()
                        Text(ExportService.formatClockTime(playback.duration))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(VulpesTheme.textMuted)
                }
            }
        }
        .padding(14)
        .vulpesCard()
    }

    private var segmentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(playback.isLoaded ? "SEGMENTS (TAP TO SEEK)" : "TIMESTAMPED SEGMENTS")
                .font(.caption.weight(.semibold))
                .foregroundStyle(VulpesTheme.textMuted)
                .tracking(0.8)

            ForEach(record.segments) { segment in
                let isActive = playback.isLoaded &&
                    playback.currentTime >= segment.startTime &&
                    playback.currentTime <= segment.endTime

                Button {
                    if playback.isLoaded {
                        playback.seek(to: segment.startTime, autoPlay: true)
                    }
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Text(ExportService.formatClockTime(segment.startTime))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(isActive ? VulpesTheme.accent : VulpesTheme.textMuted)
                            .frame(width: 50, alignment: .leading)

                        Text(segment.text.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.body)
                            .foregroundStyle(VulpesTheme.textPrimary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isActive ? VulpesTheme.pill : VulpesTheme.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isActive ? VulpesTheme.accent.opacity(0.6) : VulpesTheme.border, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var fullTextCard: some View {
        Text(record.text)
            .font(.system(size: 18, weight: .regular, design: .rounded))
            .foregroundStyle(VulpesTheme.textPrimary)
            .lineSpacing(6)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .vulpesCard()
    }
}
