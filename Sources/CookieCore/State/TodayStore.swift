import Foundation
import Observation

@MainActor
@Observable
public final class TodayStore {
    public enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case offline
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var tasks: [TodayTask] = []
    public private(set) var liveCodes: [LiveOTPCode] = []
    public private(set) var liveMail: [LiveMailItem] = []
    public private(set) var todayEvents: [CalendarEvent] = []
    public private(set) var pausedAt: Date?
    public private(set) var awaySince: Date?
    public var actionError: String?

    public static let awayThreshold: TimeInterval = 12 * 60 * 60
    public static let lastActiveDefaultsKey = "cookie.today.lastActiveAt"
    public static let awaySinceDefaultsKey = "cookie.today.awaySince"

    private var sessionID = UUID()
    private var refreshID = UUID()
    private let client: any MailNetworking
    private let cache: (any MailCaching)?
    private let defaults: UserDefaults
    private let pauseDefaultsKey = "cookie.inboxPause.pausedAt"
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private var dismissedCodeIDs: Set<String> = []
    // A recurring task keeps its ID when the Worker advances the date.
    private struct Completion: Hashable {
        let source: TodayAttentionItem.SourceKind
        let dueDate: String?
    }
    private var pendingCompletions: Set<Completion> = []
    private var needsRefresh = false

    public init(
        client: any MailNetworking,
        cache: (any MailCaching)? = nil,
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current
    ) {
        self.client = client
        self.cache = cache
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        if let stored = defaults.string(forKey: pauseDefaultsKey) {
            self.pausedAt = ISO8601Date.parse(stored)
        }
        if let storedAway = defaults.string(forKey: Self.awaySinceDefaultsKey) {
            self.awaySince = ISO8601Date.parse(storedAway)
        }
    }

    public var isPaused: Bool {
        pausedAt != nil
    }

    public var shouldShowCatchUp: Bool {
        awaySince != nil
    }

    public func recordAppActive() {
        let current = now()
        let lastActiveAt = defaults.string(forKey: Self.lastActiveDefaultsKey).flatMap(ISO8601Date.parse)
        if let lastActiveAt {
            let elapsed = current.timeIntervalSince(lastActiveAt)
            if elapsed >= Self.awayThreshold {
                if awaySince == nil {
                    awaySince = lastActiveAt
                    defaults.set(ISO8601Date.format(lastActiveAt), forKey: Self.awaySinceDefaultsKey)
                }
                defaults.set(ISO8601Date.format(current), forKey: Self.lastActiveDefaultsKey)
            } else if elapsed >= 0 {
                defaults.set(ISO8601Date.format(current), forKey: Self.lastActiveDefaultsKey)
            }
        } else {
            defaults.set(ISO8601Date.format(current), forKey: Self.lastActiveDefaultsKey)
        }
    }

    public func recordAppBackground() {
        let current = now()
        let lastActiveAt = defaults.string(forKey: Self.lastActiveDefaultsKey).flatMap(ISO8601Date.parse)
        if lastActiveAt == nil || current >= lastActiveAt! {
            defaults.set(ISO8601Date.format(current), forKey: Self.lastActiveDefaultsKey)
        }
    }

    public func markCaughtUp() {
        awaySince = nil
        defaults.removeObject(forKey: Self.awaySinceDefaultsKey)
        defaults.set(ISO8601Date.format(now()), forKey: Self.lastActiveDefaultsKey)
    }

    public var dateHeading: String {
        CookieDateFormatters.format(now(), dateFormat: "EEEE d MMMM", calendar: calendar)
    }

    public var activeCodes: [LiveOTPCode] {
        liveCodes.filter { !dismissedCodeIDs.contains($0.id) }
    }

    public var nextEvent: CalendarEvent? { nextEvent(at: now()) }

    public var availabilityHeading: String {
        availabilityHeading(at: now())
    }

    public func availabilityHeading(at referenceDate: Date) -> String {
        if isPaused {
            return "Inbox paused."
        }
        if let next = nextEvent(at: referenceDate), let start = next.startDate(calendar: calendar) {
            if start <= referenceDate, let end = next.endDate(calendar: calendar) {
                let endStr = CookieDateFormatters.format(end, dateFormat: "HH:mm", calendar: calendar)
                return "Busy until \(endStr)."
            }
            if let startTime = next.start {
                return "Clear until \(startTime)."
            }
        }
        return "Clear for today."
    }

    public func nextEvent(at referenceDate: Date) -> CalendarEvent? {
        todayEvents
            .filter { !$0.allDay }
            .sorted { ($0.start ?? "99:99") < ($1.start ?? "99:99") }
            .first { event in
                guard let end = event.endDate(calendar: calendar) else { return false }
                return end > referenceDate
            }
    }

    public var attentionItems: [TodayAttentionItem] {
        let current = now()
        var items: [TodayAttentionItem] = []
        var seenMessageIDs: Set<String> = []

        for task in tasks {
            let source = TodayAttentionItem.SourceKind.task(taskID: task.id)
            guard !pendingCompletions.contains(Completion(source: source, dueDate: task.dueDate)) else { continue }
            let due = CalendarDayFormat.dueLabel(for: task.dueDate, relativeTo: current, calendar: calendar)
            let subtitle =
                [task.description, task.messageSubject]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
            if let messageId = task.messageId {
                seenMessageIDs.insert(messageId)
            }
            items.append(
                TodayAttentionItem(
                    id: "task:\(task.id)",
                    title: task.content,
                    subtitle: subtitle,
                    dueText: due?.text,
                    isUrgent: due?.isUrgent ?? false,
                    messageID: task.messageId,
                    sourceKind: source,
                    dueDate: task.dueDate
                )
            )
        }

        for mail in liveMail
        where !seenMessageIDs.contains(mail.id)
            && (pausedAt.map { mail.sentAt <= $0 } ?? true)
            && !pendingCompletions.contains(Completion(source: .mail(messageID: mail.id), dueDate: nil))
        {
            items.append(
                TodayAttentionItem(
                    id: "mail:\(mail.id)",
                    title: mail.displaySubject,
                    subtitle: mail.previewText.isEmpty ? mail.senderName : mail.previewText,
                    dueText: nil,
                    isUrgent: mail.reason == "follow_up",
                    messageID: mail.id,
                    sourceKind: .mail(messageID: mail.id)
                )
            )
        }

        return items
    }

    public var attentionHeading: String {
        switch attentionItems.count {
        case 0: "Nothing needs you."
        case 1: "One thing needs you."
        case 2: "Two things need you."
        case 3: "Three things need you."
        case let count: "\(count) things need you."
        }
    }

    public func linkedTask(for messageID: String) -> TodayAttentionItem? {
        attentionItems.first { $0.messageID == messageID }
    }

    public func invalidate() { needsRefresh = true }

    public func loadIfNeeded() async {
        if phase == .idle || needsRefresh {
            await refresh()
        }
    }

    public func refresh() async {
        let request = UUID()
        refreshID = request
        if phase == .idle {
            phase = .loading
        }

        let todayISO = CalendarDayFormat.isoDate(now(), calendar: calendar)
        let tz = calendar.timeZone.identifier

        needsRefresh = false
        async let eventsFetch: [CalendarEvent]? = fetchEventsBestEffort(date: todayISO, timeZone: tz)

        do {
            let payload: TodayPayload = try await client.get(CookieAPIEndpoints.todayTasks(date: todayISO))
            let events = await eventsFetch
            try Task.checkCancellation()
            guard request == refreshID else { return }
            tasks = payload.tasks
            liveCodes = payload.live.codes
            liveMail = payload.live.mail
            if let events {
                todayEvents = events
            }
            phase = .loaded
        } catch is CancellationError {
            guard request == refreshID else { return }
            if phase == .loading { phase = .idle }
            return
        } catch let error as APIError where error.isOffline {
            guard request == refreshID else { return }
            if tasks.isEmpty && todayEvents.isEmpty {
                phase = .offline
            } else {
                phase = .loaded
            }
        } catch let error as APIError {
            guard request == refreshID else { return }
            if tasks.isEmpty && todayEvents.isEmpty {
                phase = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phase = .loaded
            }
        } catch {
            guard request == refreshID else { return }
            if tasks.isEmpty && todayEvents.isEmpty {
                phase = .failed(APIError.transport.userMessage)
            } else {
                actionError = APIError.transport.userMessage
                phase = .loaded
            }
        }
    }

    public func complete(_ item: TodayAttentionItem) async -> Bool {
        let occurrence = Completion(source: item.sourceKind, dueDate: item.dueDate)
        guard pendingCompletions.insert(occurrence).inserted else { return false }
        let session = sessionID
        defer { if session == sessionID { pendingCompletions.remove(occurrence) } }
        let todayISO = CalendarDayFormat.isoDate(now(), calendar: calendar)

        do {
            switch item.sourceKind {
            case .task(let taskID):
                guard tasks.contains(where: { $0.id == taskID && $0.dueDate == item.dueDate }) else { return false }
                let _: EmptyResponse = try await client.post(
                    CookieAPIEndpoints.tasks,
                    body: CompleteTaskRequest(id: taskID, today: todayISO)
                )
                guard session == sessionID else { return false }
                tasks.removeAll { $0.id == taskID && $0.dueDate == item.dueDate }
            case .mail(let messageID):
                let _: EmptyResponse = try await client.patch(
                    CookieAPIEndpoints.messages,
                    body: MessagePatchRequest(id: messageID, isArchived: true)
                )
                guard session == sessionID else { return false }
                liveMail.removeAll { $0.id == messageID }
                await cache?.updateEmailState(id: messageID, isUnread: nil, removeFromAllSegments: true)
            }
            return true
        } catch let error as APIError {
            guard session == sessionID else { return false }
            actionError = error.userMessage
            return false
        } catch {
            guard session == sessionID else { return false }
            actionError = "Couldn’t complete that item. Try again."
            return false
        }
    }

    public func dismissCode(_ code: LiveOTPCode) async -> Bool {
        let session = sessionID
        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: code.messageId, isUnread: false, isArchived: true)
            )
            guard session == sessionID else { return false }
            dismissedCodeIDs.insert(code.id)
            await cache?.updateEmailState(id: code.messageId, isUnread: false, removeFromAllSegments: true)
            return true
        } catch let error as APIError {
            guard session == sessionID else { return false }
            actionError = error.userMessage
            return false
        } catch {
            guard session == sessionID else { return false }
            actionError = "Couldn’t dismiss that code. Try again."
            return false
        }
    }

    public func togglePause() async {
        let nextPause: Date? = isPaused ? nil : now()
        pausedAt = nextPause
        persistPauseLocally(nextPause)

        if nextPause == nil { await refresh() }
    }

    public func removeLocallyByMessageID(_ messageID: String) {
        tasks.removeAll { $0.messageId == messageID }
        liveMail.removeAll { $0.id == messageID }
    }

    public func resetForSignOut() {
        sessionID = UUID()
        refreshID = UUID()
        phase = .idle
        tasks = []
        liveCodes = []
        liveMail = []
        todayEvents = []
        dismissedCodeIDs.removeAll()
        pendingCompletions.removeAll()
        needsRefresh = false
        actionError = nil
        awaySince = nil
        defaults.removeObject(forKey: Self.lastActiveDefaultsKey)
        defaults.removeObject(forKey: Self.awaySinceDefaultsKey)
        clearLocalPauseOnSignOut()
    }

    public func clearLocalPauseOnSignOut() {
        pausedAt = nil
        defaults.removeObject(forKey: pauseDefaultsKey)
    }

    private func fetchEventsBestEffort(date: String, timeZone: String) async -> [CalendarEvent]? {
        do {
            let response: CalendarEventsResponse = try await client.get(
                CookieAPIEndpoints.calendarEvents(from: date, to: date, timeZone: timeZone),
                decoder: .cookieCamelCase()
            )
            return response.events
        } catch {
            return nil
        }
    }

    private func persistPauseLocally(_ date: Date?) {
        if let date {
            defaults.set(ISO8601Date.format(date), forKey: pauseDefaultsKey)
        } else {
            defaults.removeObject(forKey: pauseDefaultsKey)
        }
    }
}
