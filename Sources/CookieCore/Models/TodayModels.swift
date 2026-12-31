import Foundation

public enum CalendarDayFormat {
    public static func isoDate(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func parseISODate(_ value: String, calendar: Calendar = .current) -> Date? {
        let parts = value.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2])
        else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    public static func dueLabel(
        for isoDueDate: String?,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_GB")
    ) -> (text: String, isUrgent: Bool)? {
        guard let isoDueDate, let due = parseISODate(isoDueDate, calendar: calendar) else {
            return nil
        }
        let todayStart = calendar.startOfDay(for: now)
        let dueStart = calendar.startOfDay(for: due)
        let dayDelta = calendar.dateComponents([.day], from: todayStart, to: dueStart).day ?? 0

        if dayDelta < 0 {
            return ("Overdue", true)
        }
        if dayDelta == 0 {
            return ("Due today", true)
        }
        if dayDelta == 1 {
            return ("Due tomorrow", true)
        }
        if dayDelta <= 5 {
            let weekday = DateFormatter()
            weekday.locale = locale
            weekday.calendar = calendar
            weekday.dateFormat = "EEEE"
            return ("Due \(weekday.string(from: due))", dayDelta <= 3)
        }

        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.dateFormat = calendar.component(.year, from: due) == calendar.component(.year, from: now)
            ? "d MMMM"
            : "d MMMM yyyy"
        return ("Due \(formatter.string(from: due))", false)
    }
}

public struct TodayTask: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let source: String
    public let content: String
    public let description: String?
    public let dueDate: String?
    public let dueTime: String?
    public let durationMinutes: Int?
    public let priority: Int?
    public let messageId: String?
    public let replyTo: String?
    public let messageSubject: String?

    public init(
        id: String,
        source: String,
        content: String,
        description: String? = nil,
        dueDate: String? = nil,
        dueTime: String? = nil,
        durationMinutes: Int? = nil,
        priority: Int? = nil,
        messageId: String? = nil,
        replyTo: String? = nil,
        messageSubject: String? = nil
    ) {
        self.id = id
        self.source = source
        self.content = content
        self.description = description
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.durationMinutes = durationMinutes
        self.priority = priority
        self.messageId = messageId
        self.replyTo = replyTo
        self.messageSubject = messageSubject
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, content, description, dueDate, dueTime, durationMinutes
        case priority, messageId, replyTo, messageSubject
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "task"
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        description = try container.decodeIfPresent(String.self, forKey: .description)
        dueDate = try container.decodeIfPresent(String.self, forKey: .dueDate)
        dueTime = try container.decodeIfPresent(String.self, forKey: .dueTime)
        durationMinutes = try container.decodeIfPresent(Int.self, forKey: .durationMinutes)
        priority = try container.decodeIfPresent(Int.self, forKey: .priority)
        messageId = try container.decodeIfPresent(String.self, forKey: .messageId)
        replyTo = try container.decodeIfPresent(String.self, forKey: .replyTo)
        messageSubject = try container.decodeIfPresent(String.self, forKey: .messageSubject)
    }
}

public struct LiveOTPCode: Codable, Hashable, Identifiable, Sendable {
    public let messageId: String
    public let code: String
    public let sender: String?
    public let subject: String?
    public let sentAt: Date?

    public var id: String { "\(messageId):\(code)" }

    public init(
        messageId: String,
        code: String,
        sender: String? = nil,
        subject: String? = nil,
        sentAt: Date? = nil
    ) {
        self.messageId = messageId
        self.code = code
        self.sender = sender
        self.subject = subject
        self.sentAt = sentAt
    }

    private enum CodingKeys: String, CodingKey {
        case messageId, code, sender, subject, sentAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        messageId = try container.decode(String.self, forKey: .messageId)
        code = try container.decode(String.self, forKey: .code)
        sender = try container.decodeIfPresent(String.self, forKey: .sender)
        subject = try container.decodeIfPresent(String.self, forKey: .subject)
        sentAt = try? container.decodeIfPresent(Date.self, forKey: .sentAt)
    }
}

public struct LiveMailItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let fromName: String?
    public let fromAddress: String
    public let subject: String?
    public let snippet: String?
    public let aiPreview: String?
    public let sentAt: Date
    public let reason: String?

    public init(
        id: String,
        fromName: String?,
        fromAddress: String,
        subject: String?,
        snippet: String? = nil,
        aiPreview: String? = nil,
        sentAt: Date,
        reason: String? = nil
    ) {
        self.id = id
        self.fromName = fromName
        self.fromAddress = fromAddress
        self.subject = subject
        self.snippet = snippet
        self.aiPreview = aiPreview
        self.sentAt = sentAt
        self.reason = reason
    }

    public var senderName: String {
        let trimmed = fromName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? fromAddress : trimmed
    }

    public var displaySubject: String {
        let trimmed = subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "(No subject)" : trimmed
    }

    public var previewText: String {
        [aiPreview, snippet]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
    }
}

public struct TodayLiveSignals: Codable, Equatable, Sendable {
    public let codes: [LiveOTPCode]
    public let mail: [LiveMailItem]

    public init(codes: [LiveOTPCode] = [], mail: [LiveMailItem] = []) {
        self.codes = codes
        self.mail = mail
    }

    private enum CodingKeys: String, CodingKey {
        case codes, mail
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        codes = (try? container.decodeIfPresent([LiveOTPCode].self, forKey: .codes)) ?? []
        mail = (try? container.decodeIfPresent([LiveMailItem].self, forKey: .mail)) ?? []
    }
}

public struct TodayPayload: Codable, Equatable, Sendable {
    public let tasks: [TodayTask]
    public let live: TodayLiveSignals

    public init(tasks: [TodayTask] = [], live: TodayLiveSignals = TodayLiveSignals()) {
        self.tasks = tasks
        self.live = live
    }

    private enum CodingKeys: String, CodingKey {
        case tasks, live
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tasks = (try? container.decodeIfPresent([TodayTask].self, forKey: .tasks)) ?? []
        live = (try? container.decodeIfPresent(TodayLiveSignals.self, forKey: .live)) ?? TodayLiveSignals()
    }
}

public struct CompleteTaskRequest: Encodable, Equatable, Sendable {
    public let id: String
    public let action: String
    public let today: String

    public init(id: String, today: String) {
        self.id = id
        self.action = "complete"
        self.today = today
    }
}

public struct CalendarEvent: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let date: String
    public let start: String?
    public let duration: Int?
    public let allDay: Bool
    public let location: String?
    public let description: String?
    public let calendar: String?

    public init(
        id: String,
        title: String,
        date: String,
        start: String? = nil,
        duration: Int? = nil,
        allDay: Bool = false,
        location: String? = nil,
        description: String? = nil,
        calendar: String? = nil
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.start = start
        self.duration = duration
        self.allDay = allDay
        self.location = location
        self.description = description
        self.calendar = calendar
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, date, start, duration, allDay, location, description, calendar
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Event"
        date = try container.decode(String.self, forKey: .date)
        start = try container.decodeIfPresent(String.self, forKey: .start)
        duration = try container.decodeIfPresent(Int.self, forKey: .duration)
        allDay = try container.decodeIfPresent(Bool.self, forKey: .allDay) ?? (start == nil)
        location = try container.decodeIfPresent(String.self, forKey: .location)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        calendar = try container.decodeIfPresent(String.self, forKey: .calendar)
    }

    public func startDate(calendar cal: Calendar = .current) -> Date? {
        guard let base = CalendarDayFormat.parseISODate(date, calendar: cal) else { return nil }
        guard !allDay, let start else { return base }
        let parts = start.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else {
            return base
        }
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: base)
    }

    public func endDate(calendar cal: Calendar = .current) -> Date? {
        guard let startDate = startDate(calendar: cal) else { return nil }
        if allDay {
            return cal.date(byAdding: .day, value: 1, to: startDate)
        }
        return cal.date(byAdding: .minute, value: max(duration ?? 30, 15), to: startDate)
    }

    public var isLeaveEvent: Bool {
        let lower = title.lowercased()
        let markers = ["leave", "holiday", "vacation", "annual leave", "ooo", "out of office", "away", "pto"]
        return markers.contains { lower.contains($0) }
    }

    public func countdownText(from now: Date, calendar cal: Calendar = .current) -> String {
        guard let startDate = startDate(calendar: cal) else { return "" }
        let minutes = Int(startDate.timeIntervalSince(now) / 60)
        if minutes <= 0 {
            return "Now"
        }
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        if hours > 0 && remainingMinutes > 0 {
            return "In \(hours) hr \(remainingMinutes) min"
        } else if hours > 0 {
            return "In \(hours) hr"
        } else {
            return "In \(remainingMinutes) min"
        }
    }
}

public struct CalendarEventsResponse: Codable, Equatable, Sendable {
    public let events: [CalendarEvent]
    public let truncated: Bool

    public init(events: [CalendarEvent], truncated: Bool = false) {
        self.events = events
        self.truncated = truncated
    }

    private enum CodingKeys: String, CodingKey {
        case events, truncated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        events = (try? container.decodeIfPresent([CalendarEvent].self, forKey: .events)) ?? []
        truncated = try container.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
    }
}

public struct TodayAttentionItem: Hashable, Identifiable, Sendable {
    public enum SourceKind: Hashable, Sendable {
        case task(taskID: String)
        case mail(messageID: String)
    }

    public let id: String
    public let title: String
    public let subtitle: String
    public let dueText: String?
    public let isUrgent: Bool
    public let messageID: String?
    public let sourceKind: SourceKind

    public init(
        id: String,
        title: String,
        subtitle: String,
        dueText: String?,
        isUrgent: Bool,
        messageID: String?,
        sourceKind: SourceKind
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.dueText = dueText
        self.isUrgent = isUrgent
        self.messageID = messageID
        self.sourceKind = sourceKind
    }
}

public struct InboxPauseResponse: Codable, Equatable, Sendable {
    public let pausedAt: Date?

    public init(pausedAt: Date?) {
        self.pausedAt = pausedAt
    }
}

public struct InboxPauseUpdateRequest: Encodable, Equatable, Sendable {
    public let pausedAt: String?

    public init(pausedAt: Date?) {
        self.pausedAt = pausedAt.map { ISO8601Date.format($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case pausedAt
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let pausedAt {
            try container.encode(pausedAt, forKey: .pausedAt)
        } else {
            try container.encodeNil(forKey: .pausedAt)
        }
    }
}

public struct TimelinePerson: Codable, Hashable, Sendable {
    public let name: String?
    public let address: String?

    public init(name: String? = nil, address: String? = nil) {
        self.name = name
        self.address = address
    }

    public var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? (address ?? "") : trimmed
    }
}

public struct TimelineItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let kind: String
    public let at: Date
    public let title: String
    public let person: TimelinePerson?
    public let ref: String?

    public init(
        id: String,
        kind: String,
        at: Date,
        title: String,
        person: TimelinePerson? = nil,
        ref: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.at = at
        self.title = title
        self.person = person
        self.ref = ref
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, at, title, person, ref
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(String.self, forKey: .kind)
        at = try container.decode(Date.self, forKey: .at)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        person = try? container.decodeIfPresent(TimelinePerson.self, forKey: .person)
        ref = try container.decodeIfPresent(String.self, forKey: .ref)
    }
}

public struct TimelineResponse: Codable, Equatable, Sendable {
    public let items: [TimelineItem]
    public let truncated: Bool

    public init(items: [TimelineItem], truncated: Bool = false) {
        self.items = items
        self.truncated = truncated
    }

    private enum CodingKeys: String, CodingKey {
        case items, truncated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? container.decodeIfPresent([TimelineItem].self, forKey: .items)) ?? []
        truncated = try container.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
    }
}

public enum CatchUpRangeOption: String, CaseIterable, Identifiable, Sendable {
    case whileAway
    case lastSevenDays
    case lastFourteenDays

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .whileAway: "While I was away"
        case .lastSevenDays: "Last 7 days"
        case .lastFourteenDays: "Last 14 days"
        }
    }
}

public struct CatchUpRow: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let messageID: String?

    public init(id: String, title: String, subtitle: String, messageID: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.messageID = messageID
    }
}

public struct CatchUpReport: Equatable, Sendable {
    public let rangeSubtitle: String
    public let actionItems: [CatchUpRow]
    public let decisionsMade: [CatchUpRow]
    public let meetingsChanged: [CatchUpRow]

    public var isEmpty: Bool {
        actionItems.isEmpty && decisionsMade.isEmpty && meetingsChanged.isEmpty
    }

    public init(
        rangeSubtitle: String,
        actionItems: [CatchUpRow],
        decisionsMade: [CatchUpRow],
        meetingsChanged: [CatchUpRow]
    ) {
        self.rangeSubtitle = rangeSubtitle
        self.actionItems = actionItems
        self.decisionsMade = decisionsMade
        self.meetingsChanged = meetingsChanged
    }
}
