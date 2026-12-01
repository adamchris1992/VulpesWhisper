import Foundation
import SwiftData

/// Source of a completed transcription.
enum TranscriptSourceType: String, Codable, Sendable, CaseIterable {
    case live
    case file
    case shareExtension

    var displayName: String {
        switch self {
        case .live:
            return "Live Mic"
        case .file:
            return "Imported File"
        case .shareExtension:
            return "Shared Media"
        }
    }

    var systemImage: String {
        switch self {
        case .live:
            return "mic.fill"
        case .file:
            return "doc.fill"
        case .shareExtension:
            return "square.and.arrow.down.fill"
        }
    }
}

/// Word-level timing metadata captured when `wordTimestamps` is enabled.
struct WordTimestamp: Codable, Sendable, Hashable {
    let word: String
    let start: TimeInterval
    let end: TimeInterval
    let probability: Float
}

/// A single timestamped segment of a transcript.
struct TranscriptSegment: Codable, Sendable, Identifiable, Hashable {
    let id: UUID
    var startTime: TimeInterval
    var endTime: TimeInterval
    var text: String
    var words: [WordTimestamp]?

    init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        text: String,
        words: [WordTimestamp]? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
        self.words = words
    }
}

/// Persistent SwiftData record for a saved transcript.
@Model
final class TranscriptRecord {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var title: String
    var text: String
    var segmentsData: Data
    var duration: TimeInterval
    var sourceTypeRaw: String
    var modelUsed: String
    var language: String
    var retainedAudioFilename: String?

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        title: String,
        text: String,
        segments: [TranscriptSegment] = [],
        duration: TimeInterval,
        sourceType: TranscriptSourceType,
        modelUsed: String,
        language: String,
        retainedAudioFilename: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.title = title
        self.text = text
        self.segmentsData = (try? JSONEncoder().encode(segments)) ?? Data()
        self.duration = duration
        self.sourceTypeRaw = sourceType.rawValue
        self.modelUsed = modelUsed
        self.language = language
        self.retainedAudioFilename = retainedAudioFilename
    }

    var sourceType: TranscriptSourceType {
        get { TranscriptSourceType(rawValue: sourceTypeRaw) ?? .live }
        set { sourceTypeRaw = newValue.rawValue }
    }

    var segments: [TranscriptSegment] {
        get {
            (try? JSONDecoder().decode([TranscriptSegment].self, from: segmentsData)) ?? []
        }
        set {
            segmentsData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }
}

/// Persistent custom find-and-replace vocabulary rule.
@Model
final class VocabularyRule {
    @Attribute(.unique) var id: UUID
    var findText: String
    var replaceText: String
    var isCaseSensitive: Bool
    var isEnabled: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        findText: String,
        replaceText: String,
        isCaseSensitive: Bool = false,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.findText = findText
        self.replaceText = replaceText
        self.isCaseSensitive = isCaseSensitive
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }
}
