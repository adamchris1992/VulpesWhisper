import Foundation

/// Thread-safe snapshot of a vocabulary replacement rule for use across actors.
struct VocabularyRuleSnapshot: Sendable, Hashable {
    let findText: String
    let replaceText: String
    let isCaseSensitive: Bool
    let isEnabled: Bool

    init(findText: String, replaceText: String, isCaseSensitive: Bool = false, isEnabled: Bool = true) {
        self.findText = findText
        self.replaceText = replaceText
        self.isCaseSensitive = isCaseSensitive
        self.isEnabled = isEnabled
    }

    init(rule: VocabularyRule) {
        self.findText = rule.findText
        self.replaceText = rule.replaceText
        self.isCaseSensitive = rule.isCaseSensitive
        self.isEnabled = rule.isEnabled
    }
}

/// Applies user-defined vocabulary replacement rules deterministically.
enum VocabularyProcessor {
    static func apply(to text: String, rules: [VocabularyRuleSnapshot]) -> String {
        guard !text.isEmpty, !rules.isEmpty else { return text }
        var output = text
        for rule in rules where rule.isEnabled && !rule.findText.isEmpty {
            let options: String.CompareOptions = rule.isCaseSensitive ? [] : [.caseInsensitive]
            output = output.replacingOccurrences(of: rule.findText, with: rule.replaceText, options: options)
        }
        return output
    }

    static func apply(to segments: [TranscriptSegment], rules: [VocabularyRuleSnapshot]) -> [TranscriptSegment] {
        guard !rules.isEmpty else { return segments }
        return segments.map { segment in
            var updated = segment
            updated.text = apply(to: segment.text, rules: rules)
            return updated
        }
    }
}
