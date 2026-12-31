import Foundation

/// Removes tracking images (1x1 open pixels and known mail-tracker endpoints)
/// from untrusted HTML before rendering, regardless of image settings.
public enum TrackingImages {
    private static let trackerURLPatterns = [
        "/track/open",
        "/wf/open",
        "track.hubspot.com/__ptq.gif",
        "mailtrack.io/trace/",
        "t.yesware.com/t/",
        "app.mixmax.com/api/track/",
        "mailfoogae.appspot.com/t?",
        "r.superhuman.com/",
        "pstmrk.it/open",
        "getresponse.com/open.html",
        "rs6.net/on.jsp",
        "open.convertkit-mail",
        "awstrack.me/i0/",
        "sendibm.com/tr/op/",
        "/open.aspx",
        "google-analytics.com/collect",
    ]

    public static func removingTrackers(from html: String) -> String {
        let bytes = Array(html.utf8)
        var kept: [UInt8] = []
        var copiedUpTo = 0
        var searchFrom = 0

        while let start = imgTagStart(in: bytes, from: searchFrom) {
            var scanner = TagScanner(bytes: bytes, index: start + 4)
            guard let attributes = scanner.readAttributes() else { break }
            let end = scanner.index + 1
            if isTracker(attributes) {
                kept += bytes[copiedUpTo..<start]
                copiedUpTo = end
            }
            searchFrom = end
        }

        guard copiedUpTo > 0 else { return html }
        kept += bytes[copiedUpTo...]
        return String(bytes: kept, encoding: .utf8) ?? html
    }

    public static func containsRemoteImage(in html: String) -> Bool {
        let bytes = Array(html.utf8)
        var searchFrom = 0
        while let start = imgTagStart(in: bytes, from: searchFrom) {
            var scanner = TagScanner(bytes: bytes, index: start + 4)
            guard let attributes = scanner.readAttributes() else { break }
            let end = scanner.index + 1
            let src = (attributes["src"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if src.hasPrefix("http://") || src.hasPrefix("https://") {
                return true
            }
            searchFrom = end
        }
        return false
    }

    private static func imgTagStart(in bytes: [UInt8], from start: Int) -> Int? {
        var index = start
        while index + 4 < bytes.count {
            if bytes[index] == UInt8(ascii: "<"), isIMGName(bytes, at: index + 1) {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func isIMGName(_ bytes: [UInt8], at index: Int) -> Bool {
        let name = bytes[index..<(index + 3)].map { $0 | 0x20 }
        return name == Array("img".utf8) && isTagNameEnd(bytes[index + 3])
    }

    private static func isTagNameEnd(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") || byte == UInt8(ascii: "\n")
            || byte == UInt8(ascii: "\r") || byte == UInt8(ascii: "/") || byte == UInt8(ascii: ">")
    }

    private static func isTracker(_ attributes: [String: String]) -> Bool {
        let source = (attributes["src"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard source.hasPrefix("http://") || source.hasPrefix("https://") else { return false }

        let style = styleDeclarations(attributes["style"] ?? "")
        let attributeSizes = [attributes["width"], attributes["height"]].compactMap { $0 }
        let styleSizes = ["width", "height", "max-width", "max-height"].compactMap { style[$0] }
        let sizes = (attributeSizes + styleSizes).compactMap { pixels($0) }
        if !sizes.isEmpty, sizes.allSatisfy({ $0 <= 1 }) {
            return true
        }
        return trackerURLPatterns.contains { source.contains($0) }
    }

    private static func styleDeclarations(_ style: String) -> [String: String] {
        var map: [String: String] = [:]
        for declaration in style.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !key.isEmpty { map[key] = value }
        }
        return map
    }

    private static func pixels(_ raw: String) -> Double? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.hasSuffix("!important") {
            cleaned = cleaned.replacingOccurrences(of: "!important", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if cleaned.hasSuffix("px") {
            cleaned.removeLast(2)
        }
        return Double(cleaned.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private struct TagScanner {
        let bytes: [UInt8]
        var index: Int

        mutating func readAttributes() -> [String: String]? {
            var attributes: [String: String] = [:]
            while index < bytes.count {
                skipWhitespace()
                guard index < bytes.count else { return nil }
                if bytes[index] == UInt8(ascii: ">") { return attributes }
                if bytes[index] == UInt8(ascii: "/") {
                    index += 1
                    continue
                }
                guard let name = readName(), !name.isEmpty else {
                    index += 1
                    continue
                }
                skipWhitespace()
                var value = ""
                if index < bytes.count, bytes[index] == UInt8(ascii: "=") {
                    index += 1
                    skipWhitespace()
                    guard let parsed = readValue() else { return nil }
                    value = parsed
                }
                attributes[name.lowercased()] = value
            }
            return nil
        }

        private mutating func skipWhitespace() {
            while index < bytes.count, isSpace(bytes[index]) {
                index += 1
            }
        }

        private func isSpace(_ byte: UInt8) -> Bool {
            byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
                || byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r")
        }

        private mutating func readName() -> String? {
            let start = index
            while index < bytes.count {
                let byte = bytes[index]
                if isSpace(byte) || byte == UInt8(ascii: "=") || byte == UInt8(ascii: ">")
                    || byte == UInt8(ascii: "/")
                {
                    break
                }
                index += 1
            }
            guard index > start else { return nil }
            return String(bytes: bytes[start..<index], encoding: .utf8)
        }

        private mutating func readValue() -> String? {
            guard index < bytes.count else { return nil }
            let first = bytes[index]
            if first == UInt8(ascii: "\"") || first == UInt8(ascii: "'") {
                index += 1
                let start = index
                while index < bytes.count, bytes[index] != first {
                    index += 1
                }
                guard index < bytes.count else { return nil }
                let value = String(bytes: bytes[start..<index], encoding: .utf8) ?? ""
                index += 1
                return value
            }
            let start = index
            while index < bytes.count, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: ">") {
                index += 1
            }
            return String(bytes: bytes[start..<index], encoding: .utf8) ?? ""
        }
    }
}
