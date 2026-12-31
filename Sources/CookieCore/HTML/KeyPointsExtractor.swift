import Foundation
import NaturalLanguage

/// Splits Cookie's thread summary, classifier preview, or plain-text excerpt into
/// up to four concise key points. Never parses sender HTML.
public enum KeyPointsExtractor {
    public static func extract(
        summary: String?,
        preview: String?,
        bodyText: String?,
        maxPoints: Int = 4
    ) -> [String] {
        guard maxPoints > 0 else { return [] }
        let source = [summary, preview, bodyText]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        guard let source else { return [] }

        let excerpt: String = if source.count > 700 {
            String(source.prefix(700)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        } else {
            source
        }

        var points: [String] = []
        let lines = excerpt.components(separatedBy: CharacterSet(charactersIn: "\n•"))
        for rawLine in lines {
            let trimmed = stripBulletPrefix(rawLine)
            guard !trimmed.isEmpty else { continue }

            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = trimmed
            var extractedFromLine = false
            tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
                let sentence = trimmed[range].trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty {
                    points.append(sentence)
                    extractedFromLine = true
                }
                return points.count < maxPoints
            }
            if !extractedFromLine, points.count < maxPoints {
                points.append(trimmed)
            }
            if points.count >= maxPoints {
                break
            }
        }
        return points
    }

    private static func stripBulletPrefix(_ raw: String) -> String {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["- ", "* ", "– ", "— "] {
            if line.hasPrefix(prefix) {
                line.removeFirst(prefix.count)
                return line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return line
    }
}
