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
    public var actionError: String?

    private let client: any MailNetworking
    private let defaults: UserDefaults
    private let pauseDefaultsKey = "cookie.inboxPause.pausedAt"
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private var dismissedCodeIDs: Set<String> = []
    private var completedItemIDs: Set<String> = []

    public init(
        client: any MailNetworking,
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current
    ) {
        self.client = client
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        if let stored = defaults.string(forKey: pauseDefaultsKey) {
            self.pausedAt = ISO8601Date.parse(stored)
        }
    }

    public var isPaused: Bool {
        pausedAt != nil
    }

    public var dateHeading: String {
        CookieDateFormatters.format(now(), dateFormat: "EEEE d MMMM", calendar: calendar)
    }

    public var activeCodes: [LiveOTPCode] {
        liveCodes.filter { !dismissedCodeIDs.contains($0.id) }
    }

    public var nextEvent: CalendarEvent? {
        let current = now()
        return todayEvents
            .filter { !$0.allDay }
            .sorted { ($0.start ?? "99:99") < ($1.start ?? "99:99") }
            .first { event in
                guard let end = event.endDate(calendar: calendar) else { return false }
                return end > current
            }
    }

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

        for task in tasks where !completedItemIDs.contains("task:\(task.id)") {
            let due = CalendarDayFormat.dueLabel(for: task.dueDate, relativeTo: current, calendar: calendar)
            let subtitle = [task.description, task.messageSubject]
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
                    sourceKind: .task(taskID: task.id)
                )
            )
        }

        if !isPaused {
            for mail in liveMail where !seenMessageIDs.contains(mail.id)
                && !completedItemIDs.contains("mail:\(mail.id)")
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

    public func loadIfNeeded() async {
        if phase == .idle {
            await refresh()
        }
    }

    public func refresh() async {
        if phase == .idle {
            phase = .loading
        }

        let todayISO = CalendarDayFormat.isoDate(now(), calendar: calendar)
        let tz = calendar.timeZone.identifier

        async let pauseSync: Void = fetchPauseStateBestEffort()
        async let eventsFetch: [CalendarEvent]? = fetchEventsBestEffort(date: todayISO, timeZone: tz)

        do {
            let payload: TodayPayload = try await client.get(CookieAPIEndpoints.todayTasks(date: todayISO))
            tasks = payload.tasks
            liveCodes = payload.live.codes
            liveMail = payload.live.mail
            if let events = await eventsFetch {
                todayEvents = events
            }
            _ = await pauseSync
            phase = .loaded
        } catch is CancellationError {
            _ = await eventsFetch
            _ = await pauseSync
            return
        } catch let error as APIError where error.isOffline {
            _ = await eventsFetch
            _ = await pauseSync
            if tasks.isEmpty && todayEvents.isEmpty {
                phase = .offline
            } else {
                phase = .loaded
            }
        } catch let error as APIError {
            _ = await eventsFetch
            _ = await pauseSync
            if tasks.isEmpty && todayEvents.isEmpty {
                phase = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phase = .loaded
            }
        } catch {
            _ = await eventsFetch
            _ = await pauseSync
            if tasks.isEmpty && todayEvents.isEmpty {
                phase = .failed(APIError.transport.userMessage)
            } else {
                actionError = APIError.transport.userMessage
                phase = .loaded
            }
        }
    }

    public func complete(_ item: TodayAttentionItem) async -> Bool {
        completedItemIDs.insert(item.id)
        let todayISO = CalendarDayFormat.isoDate(now(), calendar: calendar)

        do {
            switch item.sourceKind {
            case .task(let taskID):
                let _: EmptyResponse = try await client.post(
                    CookieAPIEndpoints.tasks,
                    body: CompleteTaskRequest(id: taskID, today: todayISO)
                )
                tasks.removeAll { $0.id == taskID }
            case .mail(let messageID):
                let _: EmptyResponse = try await client.patch(
                    CookieAPIEndpoints.messages,
                    body: MessagePatchRequest(id: messageID, isArchived: true)
                )
                liveMail.removeAll { $0.id == messageID }
            }
            return true
        } catch let error as APIError {
            completedItemIDs.remove(item.id)
            actionError = error.userMessage
            return false
        } catch {
            completedItemIDs.remove(item.id)
            actionError = "Couldn’t complete that item. Try again."
            return false
        }
    }

    public func dismissCode(_ code: LiveOTPCode) async {
        dismissedCodeIDs.insert(code.id)
        let _: EmptyResponse? = try? await client.patch(
            CookieAPIEndpoints.messages,
            body: MessagePatchRequest(id: code.messageId, isUnread: false, isArchived: true)
        )
    }

    public func togglePause() async {
        let nextPause: Date? = isPaused ? nil : now()
        pausedAt = nextPause
        persistPauseLocally(nextPause)

        do {
            let _: InboxPauseResponse = try await client.put(
                CookieAPIEndpoints.inboxPause,
                body: InboxPauseUpdateRequest(pausedAt: nextPause)
            )
        } catch let error as APIError where error == .server(status: 404) {
            // Endpoint not yet deployed on Worker; keep local pause intact.
            return
        } catch is CancellationError {
            return
        } catch {
            // Offline or transient sync error: keep local pause state so the user
            // stays protected, and re-sync on next refresh.
            return
        }
    }

    public func removeLocallyByMessageID(_ messageID: String) {
        tasks.removeAll { $0.messageId == messageID }
        liveMail.removeAll { $0.id == messageID }
    }

    public func resetForSignOut() {
        phase = .idle
        tasks = []
        liveCodes = []
        liveMail = []
        todayEvents = []
        dismissedCodeIDs.removeAll()
        completedItemIDs.removeAll()
        actionError = nil
        clearLocalPauseOnSignOut()
    }

    public func clearLocalPauseOnSignOut() {
        pausedAt = nil
        defaults.removeObject(forKey: pauseDefaultsKey)
    }

    private func fetchPauseStateBestEffort() async {
        do {
            let response: InboxPauseResponse = try await client.get(CookieAPIEndpoints.inboxPause)
            pausedAt = response.pausedAt
            persistPauseLocally(response.pausedAt)
        } catch {
            return
        }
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
