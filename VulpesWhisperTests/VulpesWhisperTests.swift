import Foundation
import Testing
@testable import VulpesWhisper

@Suite("VulpesWhisper Core Tests")
struct VulpesWhisperTests {
    @Test("VocabularyProcessor applies case-insensitive and case-sensitive rules")
    func vocabularyReplacement() {
        let rules = [
            VocabularyRuleSnapshot(findText: "whisper kit", replaceText: "WhisperKit", isCaseSensitive: false, isEnabled: true),
            VocabularyRuleSnapshot(findText: "iOS", replaceText: "iOS 18", isCaseSensitive: true, isEnabled: true),
            VocabularyRuleSnapshot(findText: "disabled", replaceText: "NOPE", isCaseSensitive: false, isEnabled: false)
        ]

        let input = "Testing whisper kit on iOS and ios with disabled rule."
        let output = VocabularyProcessor.apply(to: input, rules: rules)

        #expect(output == "Testing WhisperKit on iOS 18 and ios with disabled rule.")
    }

    @Test("ExportService formats SRT timestamps and blocks accurately")
    func srtFormatting() {
        let segments = [
            TranscriptSegment(startTime: 1.25, endTime: 4.5, text: "Hello world."),
            TranscriptSegment(startTime: 65.005, endTime: 70.0, text: "Second line.")
        ]
        let payload = ExportPayload(
            title: "Demo",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            duration: 70.0,
            modelUsed: "large-v3-turbo",
            language: "en",
            text: "Hello world. Second line.",
            segments: segments
        )

        let srt = ExportService.renderSRT(payload)
        #expect(srt.contains("1\n00:00:01,250 --> 00:00:04,500\nHello world."))
        #expect(srt.contains("2\n00:01:05,005 --> 00:01:10,000\nSecond line."))
    }

    @Test("ExportService renders Markdown with YAML frontmatter and JSON")
    func markdownAndJSONExport() throws {
        let segments = [
            TranscriptSegment(startTime: 0, endTime: 3.0, text: "On-device speech.")
        ]
        let payload = ExportPayload(
            title: "Meeting Notes",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            duration: 3.0,
            modelUsed: "small",
            language: "en",
            text: "On-device speech.",
            segments: segments
        )

        let md = ExportService.renderMarkdown(payload)
        #expect(md.contains("---"))
        #expect(md.contains("model: small"))
        #expect(md.contains("- **[00:00]** On-device speech."))

        let jsonData = try ExportService.renderJSON(payload)
        let jsonString = String(decoding: jsonData, as: UTF8.self)
        #expect(jsonString.contains("\"modelUsed\" : \"small\""))
        #expect(jsonString.contains("\"On-device speech.\""))
    }

    @Test("SharedContainer builds valid import deep-link URL")
    func sharedContainerURL() {
        let url = SharedContainer.makeImportURL(filename: "sample_audio.m4a")
        #expect(url?.absoluteString == "vulpeswhisper://import?file=sample_audio.m4a")
    }
}
