import SwiftUI

/// Presents export format selection and invokes SwiftUI `.fileExporter` or system share sheet.
struct ExportSheetView: View {
    let payload: ExportPayload
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFormat: ExportFormat = .txt
    @State private var exportDocument: TranscriptExportDocument?
    @State private var isShowingFileExporter = false
    @State private var shareFileURL: URL?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                VulpesTheme.canvas.ignoresSafeArea()

                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("EXPORT FORMAT")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(VulpesTheme.textMuted)
                            .tracking(0.8)

                        ForEach(ExportFormat.allCases) { format in
                            Button {
                                selectedFormat = format
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(format.displayName)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(VulpesTheme.textPrimary)
                                        Text(formatDescription(for: format))
                                            .font(.caption)
                                            .foregroundStyle(VulpesTheme.textMuted)
                                    }
                                    Spacer()
                                    Image(systemName: selectedFormat == format ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedFormat == format ? VulpesTheme.accent : VulpesTheme.textMuted)
                                }
                                .padding(14)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(selectedFormat == format ? VulpesTheme.pill : VulpesTheme.card)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            selectedFormat == format ? VulpesTheme.accent.opacity(0.6) : VulpesTheme.border,
                                            lineWidth: 1
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(VulpesTheme.statusError)
                    }

                    Spacer()

                    VStack(spacing: 10) {
                        Button {
                            prepareFileExport()
                        } label: {
                            Label("Save to Files", systemImage: "folder.badge.plus")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(VulpesTheme.accent)
                                )
                        }

                        Button {
                            prepareShareSheet()
                        } label: {
                            Label("Share via Sheet", systemImage: "square.and.arrow.up")
                                .font(.headline)
                                .foregroundStyle(VulpesTheme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(VulpesTheme.pill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(VulpesTheme.border, lineWidth: 1)
                                )
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Export Transcript")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(VulpesTheme.textSecondary)
                }
            }
            .fileExporter(
                isPresented: $isShowingFileExporter,
                document: exportDocument,
                contentType: selectedFormat.contentType,
                defaultFilename: "\(sanitizedFilename).\(selectedFormat.fileExtension)"
            ) { result in
                if case .failure(let error) = result {
                    errorMessage = error.localizedDescription
                } else {
                    dismiss()
                }
            }
            .sheet(item: $shareFileURL) { url in
                ActivityView(activityItems: [url])
            }
        }
        .preferredColorScheme(.dark)
    }

    private var sanitizedFilename: String {
        let cleaned = payload.title
            .replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return cleaned.isEmpty ? "VulpesWhisper_Transcript" : cleaned
    }

    private func formatDescription(for format: ExportFormat) -> String {
        switch format {
        case .txt: return "Clean paragraphs ready for notes or documents"
        case .md: return "YAML frontmatter metadata + timestamped bullets"
        case .srt: return "Standard HH:MM:SS,mmm subtitle blocks"
        case .json: return "Structured segments, timestamps, and full text"
        }
    }

    private func prepareFileExport() {
        errorMessage = nil
        do {
            let data = try ExportService.render(payload, format: selectedFormat)
            exportDocument = TranscriptExportDocument(data: data)
            isShowingFileExporter = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func prepareShareSheet() {
        errorMessage = nil
        do {
            let url = try ExportService.writeTemporaryFile(for: payload, format: selectedFormat)
            shareFileURL = url
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

private struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
