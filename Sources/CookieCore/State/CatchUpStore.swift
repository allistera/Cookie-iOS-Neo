import Foundation
import Observation

@MainActor
@Observable
public final class CatchUpStore {
    public enum Phase: Equatable {
        case idle
        case loading
        case loaded(CatchUpReport)
        case offline
        case failed(String)
    }

    public var selectedRange: CatchUpRangeOption = .whileAway
    public private(set) var phase: Phase = .idle

    private var loadID = UUID()
    private let client: any MailNetworking
    private let now: @Sendable () -> Date
    private let calendar: Calendar

    public init(
        client: any MailNetworking,
        now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current
    ) {
        self.client = client
        self.now = now
        self.calendar = calendar
    }

    public func load(openAttentionItems: [TodayAttentionItem] = []) async {
        let request = UUID()
        loadID = request
        phase = .loading

        let current = now()
        let lookbackDays: Int =
            switch selectedRange {
            case .whileAway, .lastSevenDays: 7
            case .lastFourteenDays: 14
            }

        let defaultStart = calendar.date(byAdding: .day, value: -lookbackDays, to: current) ?? current
        let fromISO = CalendarDayFormat.isoDate(defaultStart, calendar: calendar)
        let toISO = CalendarDayFormat.isoDate(current, calendar: calendar)
        // Calendar end dates are inclusive, whereas timeline uses an exclusive midnight.
        let end = calendar.date(byAdding: .day, value: 1, to: current) ?? current
        let tz = calendar.timeZone.identifier

        do {
            async let eventsTask: CalendarEventsResponse = client.get(
                CookieAPIEndpoints.calendarEvents(from: fromISO, to: toISO, timeZone: tz),
                decoder: .cookieCamelCase()
            )
            async let timelineTask: TimelineResponse = client.get(
                CookieAPIEndpoints.timeline(
                    from: fromISO, to: CalendarDayFormat.isoDate(end, calendar: calendar), timeZone: tz)
            )

            let eventsResponse = try await eventsTask
            let timelineResponse = try await timelineTask

            guard request == loadID else { return }
            let report = buildReport(
                from: defaultStart,
                to: current,
                events: eventsResponse.events,
                timeline: timelineResponse.items,
                openAttentionItems: openAttentionItems
            )
            phase = .loaded(report)
        } catch is CancellationError {
            return
        } catch let error as APIError where error.isOffline {
            guard request == loadID else { return }
            phase = .offline
        } catch let error as APIError {
            guard request == loadID else { return }
            phase = .failed(error.userMessage)
        } catch {
            guard request == loadID else { return }
            phase = .failed(APIError.transport.userMessage)
        }
    }

    private func buildReport(
        from defaultStart: Date,
        to current: Date,
        events: [CalendarEvent],
        timeline: [TimelineItem],
        openAttentionItems: [TodayAttentionItem]
    ) -> CatchUpReport {
        let leaveEvents = events.filter(\.isLeaveEvent).sorted { $0.date < $1.date }
        let rangeSubtitle: String
        var rangeStart = calendar.startOfDay(for: defaultStart)
        var rangeEnd = current
        if selectedRange == .whileAway,
            let firstLeave = leaveEvents.first,
            let lastLeave = leaveEvents.last,
            let start = CalendarDayFormat.parseISODate(firstLeave.date, calendar: calendar),
            let end = CalendarDayFormat.parseISODate(lastLeave.date, calendar: calendar)
        {
            rangeStart = start
            rangeEnd = calendar.date(byAdding: .day, value: 1, to: end) ?? current
            rangeSubtitle = "Covers \(formatRange(start: start, end: end)), the days marked as leave in your calendar."
        } else {
            rangeSubtitle = "Covers \(formatRange(start: defaultStart, end: current))."
        }

        let actionRows = openAttentionItems.map { item in
            CatchUpRow(
                id: item.id,
                title: item.title,
                subtitle: item.dueText ?? item.subtitle,
                messageID: item.messageID
            )
        }

        let decisionKeywords = ["agreed", "confirmed", "approved", "decided", "final", "end on", "will have"]
        let meetingKeywords = ["meeting", "cancelled", "canceled", "rescheduled", "moved", "review", "standup", "sync"]

        var decisions: [CatchUpRow] = []
        var meetings: [CatchUpRow] = []

        for item in timeline where item.kind == "mail_received" && item.at >= rangeStart && item.at < rangeEnd {
            let lower = item.title.lowercased()
            let sender = item.person?.displayName ?? ""
            let dateStr = CookieDateFormatters.format(item.at, dateFormat: "d MMMM", calendar: calendar)
            let subtitle = sender.isEmpty ? dateStr : "\(sender) on \(dateStr)"

            if meetingKeywords.contains(where: { lower.contains($0) }) {
                meetings.append(
                    CatchUpRow(
                        id: item.id, title: item.title, subtitle: subtitle, messageID: item.ref, sender: item.person,
                        sentAt: item.at))
            } else if decisionKeywords.contains(where: { lower.contains($0) }) {
                decisions.append(
                    CatchUpRow(
                        id: item.id, title: item.title, subtitle: subtitle, messageID: item.ref, sender: item.person,
                        sentAt: item.at))
            }
        }

        return CatchUpReport(
            rangeSubtitle: rangeSubtitle,
            actionItems: actionRows,
            decisionsMade: Array(decisions.prefix(6)),
            meetingsChanged: Array(meetings.prefix(6))
        )
    }

    private func formatRange(start: Date, end: Date) -> String {
        if calendar.isDate(start, inSameDayAs: end) {
            return CookieDateFormatters.format(start, dateFormat: "d MMMM", calendar: calendar)
        }
        if calendar.component(.month, from: start) == calendar.component(.month, from: end) {
            let startDay = CookieDateFormatters.format(start, dateFormat: "d", calendar: calendar)
            let endFull = CookieDateFormatters.format(end, dateFormat: "d MMMM", calendar: calendar)
            return "\(startDay) to \(endFull)"
        }
        let startFull = CookieDateFormatters.format(start, dateFormat: "d MMMM", calendar: calendar)
        let endFull = CookieDateFormatters.format(end, dateFormat: "d MMMM", calendar: calendar)
        return "\(startFull) to \(endFull)"
    }
}
