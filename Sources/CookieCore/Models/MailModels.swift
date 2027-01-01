import Foundation

public enum MailSegment: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case needsYou = "needs_you"
    case feed = "feed"
    case paperTrail = "paper_trail"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .feed: "Feed"
        case .paperTrail: "Paper trail"
        }
    }

    public var emptyTitle: String {
        switch self {
        case .needsYou: "No emails in your inbox."
        case .feed: "No newsletters or posts today."
        case .paperTrail: "No receipts or confirmations yet."
        }
    }

    public var emptySubtitle: String {
        switch self {
        case .needsYou:
            "Nothing to do here but nap. New mail that needs you will show up on its own."
        case .feed:
            "Newsletters received today will gather here so you can read them in one calm sweep."
        case .paperTrail:
            "Receipts, orders, and confirmations will stay filed here out of your inbox."
        }
    }

    public var queryItems: [URLQueryItem] {
        switch self {
        case .needsYou:
            [URLQueryItem(name: "folder", value: "inbox")]
        case .feed:
            [
                URLQueryItem(name: "folder", value: "label"),
                URLQueryItem(name: "label", value: "Newsletters"),
            ]
        case .paperTrail:
            [
                URLQueryItem(name: "folder", value: "label"),
                URLQueryItem(name: "label", value: "Paper Trail"),
            ]
        }
    }
}

public struct EmailLabel: Codable, Hashable, Sendable {
    public let name: String
    public let color: String?

    public init(name: String, color: String? = nil) {
        self.name = name
        self.color = color
    }
}

public struct EmailCategory: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let color: String?

    public init(id: String, name: String, color: String? = nil) {
        self.id = id
        self.name = name
        self.color = color
    }
}

public struct Recipient: Codable, Hashable, Sendable {
    public let name: String?
    public let address: String?

    public init(name: String?, address: String?) {
        self.name = name
        self.address = address
    }

    public var displayName: String? {
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedName.isEmpty { return trimmedName }
        let trimmedAddress = address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmedAddress.isEmpty ? nil : trimmedAddress
    }

    private enum CodingKeys: String, CodingKey {
        case name, address
    }

    public init(from decoder: any Decoder) throws {
        if let address = try? decoder.singleValueContainer().decode(String.self) {
            self.init(name: nil, address: address)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decodeIfPresent(String.self, forKey: .name),
            address: try container.decodeIfPresent(String.self, forKey: .address)
        )
    }
}

public struct Recipients: Codable, Hashable, Sendable {
    public let primary: [Recipient]?

    public init(primary: [Recipient]?) {
        self.primary = primary
    }

    private enum CodingKeys: String, CodingKey {
        case primary = "to"
    }
}

public struct EmailSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public private(set) var fromName: String?
    public private(set) var fromAddress: String
    public private(set) var subject: String?
    public private(set) var snippet: String?
    public let aiPreview: String?
    public private(set) var sentAt: Date
    public var isUnread: Bool
    public var isArchived: Bool
    public let isSent: Bool
    public let priority: String?
    public let labels: [EmailLabel]
    public let category: EmailCategory?
    public let recipients: Recipients?
    public let scheduledFor: Date?

    private enum CodingKeys: String, CodingKey {
        case id, fromName, fromAddress, subject, snippet, aiPreview, sentAt
        case isUnread, isArchived, isSent, priority, labels, category, recipients, scheduledFor
    }

    public init(
        id: String,
        fromName: String?,
        fromAddress: String,
        subject: String?,
        snippet: String?,
        aiPreview: String? = nil,
        sentAt: Date,
        isUnread: Bool,
        isArchived: Bool = false,
        isSent: Bool = false,
        priority: String? = nil,
        labels: [EmailLabel] = [],
        category: EmailCategory? = nil,
        recipients: Recipients? = nil,
        scheduledFor: Date? = nil
    ) {
        self.id = id
        self.fromName = fromName
        self.fromAddress = fromAddress
        self.subject = subject
        self.snippet = snippet
        self.aiPreview = aiPreview
        self.sentAt = sentAt
        self.isUnread = isUnread
        self.isArchived = isArchived
        self.isSent = isSent
        self.priority = priority
        self.labels = labels
        self.category = category
        self.recipients = recipients
        self.scheduledFor = scheduledFor
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        fromName = try container.decodeIfPresent(String.self, forKey: .fromName)
        fromAddress = try container.decodeIfPresent(String.self, forKey: .fromAddress) ?? ""
        subject = try container.decodeIfPresent(String.self, forKey: .subject)
        snippet = try container.decodeIfPresent(String.self, forKey: .snippet)
        aiPreview = try container.decodeIfPresent(String.self, forKey: .aiPreview)
        sentAt = try container.decode(Date.self, forKey: .sentAt)
        isUnread = try container.decodeIfPresent(Bool.self, forKey: .isUnread) ?? false
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        isSent = try container.decodeIfPresent(Bool.self, forKey: .isSent) ?? false
        priority = try container.decodeIfPresent(String.self, forKey: .priority)
        labels = (try? container.decodeIfPresent([EmailLabel].self, forKey: .labels)) ?? []
        category = try? container.decodeIfPresent(EmailCategory.self, forKey: .category)
        recipients = try? container.decodeIfPresent(Recipients.self, forKey: .recipients)
        scheduledFor = try? container.decodeIfPresent(Date.self, forKey: .scheduledFor)
    }

    mutating func fillMissingEnvelope(from body: MessageBody) {
        guard fromAddress.isEmpty || sentAt == .distantPast else { return }
        if let actual = body.subject { subject = actual }
        if let message = body.thread.first(where: { $0.id == id }) {
            fromName = message.fromName
            fromAddress = message.fromAddress
            sentAt = message.sentAt
            snippet = message.snippet
        }
    }

    public var senderName: String {
        let trimmed = fromName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? (fromAddress.isEmpty ? "Unknown sender" : fromAddress) : trimmed
    }

    public var displayName: String {
        guard isSent, let recipient = recipients?.primary?.first?.displayName else {
            return senderName
        }
        return "To: \(recipient)"
    }

    public var displaySubject: String {
        let trimmed = subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "(No subject)" : trimmed
    }

    public var previewText: String {
        let candidate = [aiPreview, snippet]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return candidate ?? ""
    }

    public var initials: String {
        let parts =
            senderName
            .split(whereSeparator: { $0.isWhitespace || $0 == "." || $0 == "_" || $0 == "-" })
            .map(String.init)
            .filter { !$0.isEmpty }
        if parts.count >= 2, let first = parts[0].first, let second = parts[1].first {
            return "\(first)\(second)".uppercased()
        }
        return String(senderName.prefix(2)).uppercased()
    }

    public func isFromToday(relativeTo now: Date = Date(), calendar: Calendar = .current) -> Bool {
        calendar.isDate(sentAt, inSameDayAs: now)
    }

    public func formattedListDate(
        relativeTo now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_GB")
    ) -> String {
        let format: String =
            if calendar.isDate(sentAt, inSameDayAs: now) {
                "HH:mm"
            } else if calendar.component(.year, from: sentAt) == calendar.component(.year, from: now) {
                "d MMM"
            } else {
                "d MMM yyyy"
            }
        return CookieDateFormatters.format(sentAt, dateFormat: format, calendar: calendar, locale: locale)
    }

    public func formattedDetailDate(
        relativeTo now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_GB")
    ) -> String {
        if sentAt == .distantPast { return "" }
        let format =
            calendar.component(.year, from: sentAt) == calendar.component(.year, from: now)
            ? "d MMMM"
            : "d MMMM yyyy"
        return CookieDateFormatters.format(sentAt, dateFormat: format, calendar: calendar, locale: locale)
    }
}

public struct EmailsPageResponse: Codable, Equatable, Sendable {
    public let emails: [EmailSummary]
    public let nextCursor: String?

    public init(emails: [EmailSummary], nextCursor: String? = nil) {
        self.emails = emails
        self.nextCursor = nextCursor
    }
}

public struct ThreadMessage: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let fromName: String?
    public let fromAddress: String
    public let snippet: String?
    public let sentAt: Date
    public let isSent: Bool

    public init(
        id: String,
        fromName: String?,
        fromAddress: String,
        snippet: String?,
        sentAt: Date,
        isSent: Bool = false
    ) {
        self.id = id
        self.fromName = fromName
        self.fromAddress = fromAddress
        self.snippet = snippet
        self.sentAt = sentAt
        self.isSent = isSent
    }

    private enum CodingKeys: String, CodingKey {
        case id, fromName, fromAddress, snippet, sentAt, isSent
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        fromName = try container.decodeIfPresent(String.self, forKey: .fromName)
        fromAddress = try container.decodeIfPresent(String.self, forKey: .fromAddress) ?? ""
        snippet = try container.decodeIfPresent(String.self, forKey: .snippet)
        sentAt = try container.decode(Date.self, forKey: .sentAt)
        isSent = try container.decodeIfPresent(Bool.self, forKey: .isSent) ?? false
    }
}

public struct MessageAttachment: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let filename: String
    public let contentType: String?
    public let sizeBytes: Int?
    public let downloadable: Bool

    public init(
        id: String,
        filename: String,
        contentType: String? = nil,
        sizeBytes: Int? = nil,
        downloadable: Bool = false
    ) {
        self.id = id
        self.filename = filename
        self.contentType = contentType
        self.sizeBytes = sizeBytes
        self.downloadable = downloadable
    }

    private enum CodingKeys: String, CodingKey {
        case id, filename, contentType, sizeBytes, downloadable
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        filename = try container.decodeIfPresent(String.self, forKey: .filename) ?? "Attachment"
        contentType = try container.decodeIfPresent(String.self, forKey: .contentType)
        sizeBytes = try container.decodeIfPresent(Int.self, forKey: .sizeBytes)
        downloadable = try container.decodeIfPresent(Bool.self, forKey: .downloadable) ?? false
    }
}

public struct MessageBody: Codable, Equatable, Sendable {
    public let id: String
    public let threadId: String?
    public let subject: String?
    public let bodyHtml: String?
    public let bodyText: String?
    public let threadSummary: String?
    public let threadLatestMessageId: String?
    public let thread: [ThreadMessage]
    public let attachments: [MessageAttachment]

    public init(
        id: String,
        threadId: String? = nil,
        subject: String? = nil,
        bodyHtml: String?,
        bodyText: String?,
        threadSummary: String? = nil,
        threadLatestMessageId: String? = nil,
        thread: [ThreadMessage] = [],
        attachments: [MessageAttachment] = []
    ) {
        self.id = id
        self.threadId = threadId
        self.subject = subject
        self.bodyHtml = bodyHtml
        self.bodyText = bodyText
        self.threadSummary = threadSummary
        self.threadLatestMessageId = threadLatestMessageId
        self.thread = thread
        self.attachments = attachments
    }

    private enum CodingKeys: String, CodingKey {
        case id, threadId, subject, bodyHtml, bodyText
        case threadSummary, threadLatestMessageId, thread, attachments
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        threadId = try container.decodeIfPresent(String.self, forKey: .threadId)
        subject = try container.decodeIfPresent(String.self, forKey: .subject)
        bodyHtml = try container.decodeIfPresent(String.self, forKey: .bodyHtml)
        bodyText = try container.decodeIfPresent(String.self, forKey: .bodyText)
        threadSummary = try container.decodeIfPresent(String.self, forKey: .threadSummary)
        threadLatestMessageId = try container.decodeIfPresent(String.self, forKey: .threadLatestMessageId)
        thread = (try? container.decodeIfPresent([ThreadMessage].self, forKey: .thread)) ?? []
        attachments = (try? container.decodeIfPresent([MessageAttachment].self, forKey: .attachments)) ?? []
    }
}

public struct SearchResponse: Decodable, Equatable, Sendable {
    public let query: String
    public let results: [EmailSummary]
    public let estimatedTotalHits: Int?

    public init(query: String, results: [EmailSummary], estimatedTotalHits: Int? = nil) {
        self.query = query
        self.results = results
        self.estimatedTotalHits = estimatedTotalHits
    }
}

public struct MessagePatchRequest: Encodable, Equatable, Sendable {
    public let id: String
    public let isUnread: Bool?
    public let isArchived: Bool?
    public let scheduledFor: String?
    private let includeScheduledForNull: Bool

    public init(
        id: String,
        isUnread: Bool? = nil,
        isArchived: Bool? = nil,
        scheduledFor: Date? = nil,
        clearSchedule: Bool = false
    ) {
        self.id = id
        self.isUnread = isUnread
        self.isArchived = isArchived
        self.scheduledFor = scheduledFor.map { ISO8601Date.format($0) }
        self.includeScheduledForNull = clearSchedule
    }

    private enum CodingKeys: String, CodingKey {
        case id, isUnread, isArchived, scheduledFor
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        if let isUnread { try container.encode(isUnread, forKey: .isUnread) }
        if let isArchived { try container.encode(isArchived, forKey: .isArchived) }
        if let scheduledFor {
            try container.encode(scheduledFor, forKey: .scheduledFor)
        } else if includeScheduledForNull {
            try container.encodeNil(forKey: .scheduledFor)
        }
    }
}

public enum SnoozePreset: String, CaseIterable, Identifiable, Sendable {
    case laterToday
    case tomorrowMorning
    case nextWeek

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .laterToday: "Later today"
        case .tomorrowMorning: "Tomorrow morning"
        case .nextWeek: "Next week"
        }
    }

    public var systemImage: String {
        switch self {
        case .laterToday: "sun.max"
        case .tomorrowMorning: "sunrise"
        case .nextWeek: "calendar"
        }
    }

    public func targetDate(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .laterToday:
            let threeHoursLater = calendar.date(byAdding: .hour, value: 3, to: now) ?? now
            if calendar.isDate(threeHoursLater, inSameDayAs: now) {
                return threeHoursLater
            }
            return SnoozePreset.tomorrowMorning.targetDate(from: now, calendar: calendar)
        case .tomorrowMorning:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        case .nextWeek:
            let startOfNextWeek = calendar.nextDate(
                after: now,
                matching: DateComponents(hour: 8, minute: 0, weekday: 2),
                matchingPolicy: .nextTime
            )
            return startOfNextWeek ?? calendar.date(byAdding: .day, value: 7, to: now) ?? now
        }
    }
}
