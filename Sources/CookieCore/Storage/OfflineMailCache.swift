import Foundation

public protocol MailCaching: Sendable {
    func saveEmails(_ emails: [EmailSummary], for segment: MailSegment) async
    func loadEmails(for segment: MailSegment) async -> [EmailSummary]?
    func saveBody(_ body: MessageBody) async
    func loadBody(id: String) async -> MessageBody?
    func updateEmailState(id: String, isUnread: Bool?, removeFromAllSegments: Bool) async
    func searchCachedEmails(query: String) async -> [EmailSummary]
    func clearAll() async
}

/// Protected on-device offline mail cache.
/// Files are stored inside Application Support with `isExcludedFromBackup = true`
/// and written atomically with `.completeFileProtection` on iOS so cached email
/// is hardware-encrypted whenever the device is locked, and wiped on sign-out.
/// Keeps an actor-isolated in-memory mirror of segment lists to avoid repeated
/// disk reads during offline search and tab switches.
public actor OfflineMailCache: MailCaching {
    private let directoryURL: URL
    private let fileManager: FileManager
    private let maxCachedBodies: Int
    private var memorySegments: [MailSegment: [EmailSummary]] = [:]

    public init(directoryURL: URL? = nil, fileManager: FileManager = .default, maxCachedBodies: Int = 100) {
        self.fileManager = fileManager
        self.maxCachedBodies = maxCachedBodies
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.directoryURL = base.appendingPathComponent("CookieOfflineMail", isDirectory: true)
        }
    }

    public func saveEmails(_ emails: [EmailSummary], for segment: MailSegment) async {
        memorySegments[segment] = emails
        do {
            try ensureDirectory()
            let data = try JSONEncoder.cookieAPI().encode(emails)
            try writeProtected(data, to: segmentFileURL(for: segment))
        } catch {
            return
        }
    }

    public func loadEmails(for segment: MailSegment) async -> [EmailSummary]? {
        if let cached = memorySegments[segment] {
            return cached
        }
        let url = segmentFileURL(for: segment)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder.cookieAPI().decode([EmailSummary].self, from: data)
        else {
            return nil
        }
        memorySegments[segment] = decoded
        return decoded
    }

    public func saveBody(_ body: MessageBody) async {
        do {
            try ensureDirectory()
            let bodiesDir = bodiesDirectoryURL()
            try ensureDirectory(at: bodiesDir)
            let data = try JSONEncoder.cookieAPI().encode(body)
            try writeProtected(data, to: bodyFileURL(id: body.id))
            pruneBodiesIfNeeded(in: bodiesDir)
        } catch {
            return
        }
    }

    public func loadBody(id: String) async -> MessageBody? {
        let url = bodyFileURL(id: id)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.cookieAPI().decode(MessageBody.self, from: data)
    }

    public func updateEmailState(id: String, isUnread: Bool?, removeFromAllSegments: Bool) async {
        for segment in MailSegment.allCases {
            guard var emails = await loadEmails(for: segment) else { continue }
            var changed = false
            if removeFromAllSegments {
                let before = emails.count
                emails.removeAll { $0.id == id }
                changed = emails.count != before
            } else if let isUnread {
                for index in emails.indices where emails[index].id == id {
                    if emails[index].isUnread != isUnread {
                        emails[index].isUnread = isUnread
                        changed = true
                    }
                }
            }
            if changed {
                await saveEmails(emails, for: segment)
            }
        }
    }

    public func searchCachedEmails(query: String) async -> [EmailSummary] {
        let needles = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !needles.isEmpty else { return [] }

        var seen: Set<String> = []
        var matches: [EmailSummary] = []

        for segment in MailSegment.allCases {
            guard let emails = await loadEmails(for: segment) else { continue }
            for email in emails where seen.insert(email.id).inserted {
                let haystack = [
                    email.senderName,
                    email.fromAddress,
                    email.displaySubject,
                    email.previewText,
                ].joined(separator: " ").lowercased()

                if needles.allSatisfy({ haystack.contains($0) }) {
                    matches.append(email)
                }
            }
        }

        return matches.sorted { $0.sentAt > $1.sentAt }
    }

    public func clearAll() async {
        memorySegments.removeAll()
        try? fileManager.removeItem(at: directoryURL)
    }

    private func ensureDirectory() throws {
        try ensureDirectory(at: directoryURL)
    }

    private func ensureDirectory(at url: URL) throws {
        if !fileManager.fileExists(atPath: url.path) {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableURL = url
        try? mutableURL.setResourceValues(resourceValues)
    }

    private func writeProtected(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    private func segmentFileURL(for segment: MailSegment) -> URL {
        directoryURL.appendingPathComponent("segment-\(segment.rawValue).json")
    }

    private func bodiesDirectoryURL() -> URL {
        directoryURL.appendingPathComponent("bodies", isDirectory: true)
    }

    private func bodyFileURL(id: String) -> URL {
        let safeName = id.unicodeScalars.map { scalar -> String in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" ? String(scalar) : "_"
        }.joined()
        return bodiesDirectoryURL().appendingPathComponent("\(safeName).json")
    }

    private func pruneBodiesIfNeeded(in directory: URL) {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ), urls.count > maxCachedBodies else { return }

        let sorted = urls.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }

        for url in sorted.dropFirst(maxCachedBodies) {
            try? fileManager.removeItem(at: url)
        }
    }
}
