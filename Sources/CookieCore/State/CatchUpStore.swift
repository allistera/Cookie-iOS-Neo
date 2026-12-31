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
        phase = .loading

        let current = now()
        let lookbackDays: Int = switch selectedRange {
        case .whileAway, .lastSevenDays: 7
        case .lastFourteenDays: 14
        }

        let defaultStart = calendar.date(byAdding: .day, value: -lookbackDays, to: current) ?? current
        let fromISO = CalendarDayFormat.isoDate(defaultStart, calendar: calendar)
        let toISO = CalendarDayFormat.isoDate(current, calendar: calendar)
        let tz = calendar.timeZone.identifier

        do {
            async let eventsTask: CalendarEventsResponse = client.get(
                CookieAPIEndpoints.calendarEvents(from: fromISO, to: toISO, timeZone: tz),
                decoder: .cookieCamelCase()
            )
            async let timelineTask: TimelineResponse = client.get(
                CookieAPIEndpoints.timeline(from: fromISO, to: toISO, timeZone: tz)
            )

            let eventsResponse = try await eventsTask
            let timelineResponse = try await timelineTask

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
            phase = .offline
        } catch let error as APIError {
            phase = .failed(error.userMessage)
        } catch {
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
        if selectedRange == .whileAway,
           let firstLeave = leaveEvents.first,
           let lastLeave = leaveEvents.last,
           let start = CalendarDayFormat.parseISODate(firstLeave.date, calendar: calendar),
           let end = CalendarDayFormat.parseISODate(lastLeave.date, calendar: calendar)
        {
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

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_GB")
        dateFormatter.calendar = calendar
        dateFormatter.dateFormat = "d MMMM"

        let decisionKeywords = ["agreed", "confirmed", "approved", "decided", "final", "end on", "will have"]
        let meetingKeywords = ["meeting", "cancelled", "canceled", "rescheduled", "moved", "review", "standup", "sync"]

        var decisions: [CatchUpRow] = []
        var meetings: [CatchUpRow] = []

        for item in timeline where item.kind == "mail_received" {
            let lower = item.title.lowercased()
            let sender = item.person?.displayName ?? ""
            let dateStr = dateFormatter.string(from: item.at)
            let subtitle = sender.isEmpty ? dateStr : "\(sender) on \(dateStr)"

            if meetingKeywords.contains(where: { lower.contains($0) }) {
                meetings.append(CatchUpRow(id: item.id, title: item.title, subtitle: subtitle, messageID: item.ref))
            } else if decisionKeywords.contains(where: { lower.contains($0) }) || decisions.count < 2 {
                decisions.append(CatchUpRow(id: item.id, title: item.title, subtitle: subtitle, messageID: item.ref))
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
        let dayOnly = DateFormatter()
        dayOnly.locale = Locale(identifier: "en_GB")
        dayOnly.calendar = calendar
        dayOnly.dateFormat = "d"

        let dayMonth = DateFormatter()
        dayMonth.locale = Locale(identifier: "en_GB")
        dayMonth.calendar = calendar
        dayMonth.dateFormat = "d MMMM"

        if calendar.component(.month, from: start) == calendar.component(.month, from: end) {
            return "\(dayOnly.string(from: start)) to \(dayMonth.string(from: end))"
        }
        return "\(dayMonth.string(from: start)) to \(dayMonth.string(from: end))"
    }
}
