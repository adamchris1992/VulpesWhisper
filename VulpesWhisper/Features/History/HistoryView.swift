import SwiftData
import SwiftUI

/// Searchable list of saved live and file transcripts stored in SwiftData.
struct HistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TranscriptRecord.createdAt, order: .reverse) private var records: [TranscriptRecord]

    @State private var searchText = ""

    private var filteredRecords: [TranscriptRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return records }
        return records.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.text.localizedCaseInsensitiveContains(query) ||
            $0.modelUsed.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                VulpesTheme.canvas.ignoresSafeArea()

                if records.isEmpty {
                    emptyHistoryView
                } else {
                    List {
                        ForEach(filteredRecords) { record in
                            NavigationLink(value: record.id) {
                                HistoryRowView(record: record)
                            }
                            .listRowBackground(VulpesTheme.card)
                            .listRowSeparatorTint(VulpesTheme.border)
                        }
                        .onDelete(perform: deleteRecords)
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("History")
            .searchable(text: $searchText, prompt: "Search transcripts")
            .navigationDestination(for: UUID.self) { recordID in
                if let record = records.first(where: { $0.id == recordID }) {
                    HistoryDetailView(record: record)
                } else {
                    Text("Transcript not found")
                        .foregroundStyle(VulpesTheme.textMuted)
                }
            }
        }
    }

    private var emptyHistoryView: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(VulpesTheme.textMuted)
            Text("No Saved Transcripts")
                .font(.headline)
                .foregroundStyle(VulpesTheme.textPrimary)
            Text("Completed live recordings and imported media files appear here automatically.")
                .font(.subheadline)
                .foregroundStyle(VulpesTheme.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
        }
    }

    private func deleteRecords(at offsets: IndexSet) {
        let targets = offsets.map { filteredRecords[$0] }
        for record in targets {
            if let audioURL = SharedContainer.retainedAudioURL(for: record.retainedAudioFilename) {
                try? FileManager.default.removeItem(at: audioURL)
            }
            modelContext.delete(record)
        }
        try? modelContext.save()
    }
}

private struct HistoryRowView: View {
    let record: TranscriptRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: record.sourceType.systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(VulpesTheme.accent)

                Text(record.title)
                    .font(.headline)
                    .foregroundStyle(VulpesTheme.textPrimary)
                    .lineLimit(1)

                Spacer()

                Text(ExportService.formatClockTime(record.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(VulpesTheme.textMuted)
            }

            Text(record.text)
                .font(.subheadline)
                .foregroundStyle(VulpesTheme.textSecondary)
                .lineLimit(2)

            HStack(spacing: 8) {
                Text(record.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption2)
                    .foregroundStyle(VulpesTheme.textMuted)

                Text("•")
                    .font(.caption2)
                    .foregroundStyle(VulpesTheme.textMuted)

                Text(record.modelUsed)
                    .font(.caption2.monospaced())
                    .foregroundStyle(VulpesTheme.textMuted)

                if record.retainedAudioFilename != nil {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.caption2)
                        .foregroundStyle(VulpesTheme.accentHighlight)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
