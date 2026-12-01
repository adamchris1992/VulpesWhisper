import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Supported transcript export formats.
enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case txt
    case md
    case srt
    case json

    var id: String { rawValue }

    var fileExtension: String { rawValue }

    var displayName: String {
        switch self {
        case .txt: return "Plain Text (.txt)"
        case .md: return "Markdown (.md)"
        case .srt: return "Subtitles (.srt)"
        case .json: return "JSON (.json)"
        }
    }

    var contentType: UTType {
        switch self {
        case .txt: return .plainText
        case .md: return UTType(filenameExtension: "md") ?? .plainText
        case .srt: return UTType(filenameExtension: "srt") ?? .plainText
        case .json: return .json
        }
    }
}

/// Payload used to render any transcript into `.txt`, `.md`, `.srt`, or `.json`.
struct ExportPayload: Sendable {
    let title: String
    let createdAt: Date
    let duration: TimeInterval
    let modelUsed: String
    let language: String
    let text: String
    let segments: [TranscriptSegment]

    init(
        title: String = "Transcript",
        createdAt: Date = Date(),
        duration: TimeInterval,
        modelUsed: String,
        language: String,
        text: String,
        segments: [TranscriptSegment]
    ) {
        self.title = title
        self.createdAt = createdAt
        self.duration = duration
        self.modelUsed = modelUsed
        self.language = language
        self.text = text
        self.segments = segments
    }

    @MainActor
    init(record: TranscriptRecord) {
        self.title = record.title
        self.createdAt = record.createdAt
        self.duration = record.duration
        self.modelUsed = record.modelUsed
        self.language = record.language
        self.text = record.text
        self.segments = record.segments
    }
}

/// SwiftUI `FileDocument` wrapper for `.fileExporter`.
struct TranscriptExportDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.plainText, .json]
    }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Handles clipboard copy and temporary file export generation.
enum ExportService {
    @MainActor
    static func copyToClipboard(_ text: String) {
        UIPasteboard.general.string = text
    }

    static func render(_ payload: ExportPayload, format: ExportFormat) throws -> Data {
        switch format {
        case .txt:
            let content = renderPlainText(payload)
            return Data(content.utf8)
        case .md:
            let content = renderMarkdown(payload)
            return Data(content.utf8)
        case .srt:
            let content = renderSRT(payload)
            return Data(content.utf8)
        case .json:
            return try renderJSON(payload)
        }
    }

    static func writeTemporaryFile(for payload: ExportPayload, format: ExportFormat) throws -> URL {
        let data = try render(payload, format: format)
        let sanitizedTitle = payload.title
            .replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let baseName = sanitizedTitle.isEmpty ? "VulpesWhisper_Transcript" : sanitizedTitle
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(baseName).\(format.fileExtension)")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    static func renderPlainText(_ payload: ExportPayload) -> String {
        if !payload.segments.isEmpty {
            let joined = payload.segments
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            if !joined.isEmpty {
                return joined
            }
        }
        return payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func renderMarkdown(_ payload: ExportPayload) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]

        var lines: [String] = [
            "---",
            "title: \"\(payload.title.replacingOccurrences(of: "\"", with: "\\\""))\"",
            "date: \(isoFormatter.string(from: payload.createdAt))",
            "duration: \(formatClockTime(payload.duration))",
            "model: \(payload.modelUsed)",
            "language: \(payload.language)",
            "---",
            "",
            "# \(payload.title)",
            ""
        ]

        if payload.segments.isEmpty {
            lines.append(payload.text.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            for segment in payload.segments {
                let trimmed = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                lines.append("- **[\(formatClockTime(segment.startTime))]** \(trimmed)")
            }
        }

        return lines.joined(separator: "\n") + "\n"
    }

    static func renderSRT(_ payload: ExportPayload) -> String {
        let effectiveSegments: [TranscriptSegment]
        if payload.segments.isEmpty {
            let trimmed = payload.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return ""
            }
            effectiveSegments = [
                TranscriptSegment(startTime: 0, endTime: max(payload.duration, 1.0), text: trimmed)
            ]
        } else {
            effectiveSegments = payload.segments.filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }

        var blocks: [String] = []
        for (index, segment) in effectiveSegments.enumerated() {
            let start = formatSRTTimestamp(segment.startTime)
            let end = formatSRTTimestamp(max(segment.endTime, segment.startTime + 0.1))
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            blocks.append("\(index + 1)\n\(start) --> \(end)\n\(text)")
        }
        return blocks.joined(separator: "\n\n") + (blocks.isEmpty ? "" : "\n")
    }

    private struct JSONExportBody: Codable {
        let title: String
        let createdAt: Date
        let duration: TimeInterval
        let modelUsed: String
        let language: String
        let text: String
        let segments: [TranscriptSegment]
    }

    static func renderJSON(_ payload: ExportPayload) throws -> Data {
        let body = JSONExportBody(
            title: payload.title,
            createdAt: payload.createdAt,
            duration: payload.duration,
            modelUsed: payload.modelUsed,
            language: payload.language,
            text: payload.text,
            segments: payload.segments
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(body)
    }

    static func formatClockTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    static func formatSRTTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let totalMilliseconds = Int((clamped * 1000).rounded(.down))
        let hours = totalMilliseconds / 3_600_000
        let minutes = (totalMilliseconds % 3_600_000) / 60_000
        let secs = (totalMilliseconds % 60_000) / 1_000
        let millis = totalMilliseconds % 1_000
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, secs, millis)
    }
}
