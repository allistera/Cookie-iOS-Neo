import Foundation
import Testing
#if COOKIE_APP_TESTS
@testable import Cookie
#else
@testable import CookieCore
#endif

private actor StubTodayNetwork: MailNetworking {
    var tasksPayload = TodayPayload()
    var events: [CalendarEvent] = []
    var timeline: [TimelineItem] = []
    var pausedAt: Date?
    var completedTaskIDs: [String] = []
    var pauseUpdates: [String?] = []
    var failWith: APIError?

    func configure(
        tasks: TodayPayload,
        events: [CalendarEvent],
        timeline: [TimelineItem] = [],
        pausedAt: Date? = nil
    ) {
        self.tasksPayload = tasks
        self.events = events
        self.timeline = timeline
        self.pausedAt = pausedAt
    }

    func setFail(_ error: APIError?) {
        failWith = error
    }

    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if let failWith { throw failWith }
        if endpoint.path == "/tasks" {
            let data = try JSONEncoder.cookieAPI().encode(tasksPayload)
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/calendar-events" {
            let data = try JSONEncoder.cookieCamelCase().encode(CalendarEventsResponse(events: events))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/timeline" {
            let data = try JSONEncoder.cookieAPI().encode(TimelineResponse(items: timeline))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/emails/inbox-pause" {
            let data = try JSONEncoder.cookieAPI().encode(InboxPauseResponse(pausedAt: pausedAt))
            return try decoder.decode(Response.self, from: data)
        }
        throw APIError.server(status: 404)
    }

    func post<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if let failWith { throw failWith }
        if endpoint.path == "/tasks", let req = body as? CompleteTaskRequest {
            completedTaskIDs.append(req.id)
            if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
                return empty
            }
        }
        throw APIError.server(status: 404)
    }

    func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if let failWith { throw failWith }
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.decoding
    }

    func put<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if let failWith { throw failWith }
        if endpoint.path == "/emails/inbox-pause", let req = body as? InboxPauseUpdateRequest {
            pauseUpdates.append(req.pausedAt)
            pausedAt = req.pausedAt.flatMap { ISO8601Date.parse($0) }
            let data = try JSONEncoder.cookieAPI().encode(InboxPauseResponse(pausedAt: pausedAt))
            return try decoder.decode(Response.self, from: data)
        }
        throw APIError.server(status: 404)
    }

    func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.decoding
    }

    func uploadMultipart<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        fileData: Data,
        filename: String,
        mimeType: String,
        extraFields: [String: String],
        decoder: JSONDecoder
    ) async throws -> Response {
        throw APIError.server(status: 404)
    }
}

@Suite("Today, Inbox Pause, and Catch Up")
struct TodayAndCatchUpTests {
    @Test("Today builds live availability, next event countdown, attention list, and syncs task completion + pause")
    @MainActor
    func todayScheduleCompleteAndPauseSync() async {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601Date.parse("2026-12-29T10:24:00Z")!

        let client = StubTodayNetwork()
        let task1 = TodayTask(
            id: "t-1",
            source: "email",
            content: "Submit your December timesheet",
            description: "Only 3 billable days are logged.",
            dueDate: "2026-12-31",
            messageId: "msg-timesheet"
        )
        let task2 = TodayTask(
            id: "t-2",
            source: "email",
            content: "Renew allisterantosik.com",
            description: "The automatic renewal didn't go through.",
            dueDate: "2027-01-20",
            messageId: "msg-renewal"
        )
        let event = CalendarEvent(
            id: "e-1",
            title: "Pick up Elsie",
            date: "2026-12-29",
            start: "15:00",
            duration: 30,
            allDay: false
        )
        await client.configure(
            tasks: TodayPayload(tasks: [task1, task2]),
            events: [event]
        )

        let suite = "com.cookie.tests.today.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = TodayStore(client: client, defaults: defaults, now: { now }, calendar: utc)

        await store.refresh()
        #expect(store.phase == .loaded)
        #expect(store.availabilityHeading == "Clear until 15:00.")
        #expect(store.attentionHeading == "Two things need you.")
        #expect(store.nextEvent?.title == "Pick up Elsie")
        #expect(store.nextEvent?.countdownText(from: now, calendar: utc) == "In 4 hr 36 min")
        #expect(store.attentionItems.count == 2)
        #expect(store.attentionItems[0].isUrgent == true)
        #expect(store.attentionItems[1].isUrgent == false)
        #expect(store.linkedTask(for: "msg-timesheet")?.title == "Submit your December timesheet")

        // Complete a task and verify server POST /tasks sync.
        let done = await store.complete(store.attentionItems[0])
        #expect(done == true)
        #expect(store.attentionItems.count == 1)
        #expect(await client.completedTaskIDs == ["t-1"])

        // Pause and resume inbox, verifying PUT /emails/inbox-pause sync.
        await store.togglePause()
        #expect(store.isPaused == true)
        #expect(store.availabilityHeading == "Inbox paused.")

        await store.togglePause()
        #expect(store.isPaused == false)
        let updates = await client.pauseUpdates
        #expect(updates.count == 2)
        #expect(updates[0] != nil)
        #expect(updates[1] == nil)

        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Catch up detects calendar leave window and groups decisions and meeting changes")
    @MainActor
    func catchUpDetectsLeaveAndGroupsTimeline() async {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601Date.parse("2026-12-29T10:00:00Z")!

        let client = StubTodayNetwork()
        let leaveStart = CalendarEvent(id: "l-1", title: "Annual leave", date: "2026-12-21", allDay: true)
        let leaveEnd = CalendarEvent(id: "l-2", title: "Annual leave", date: "2026-12-28", allDay: true)
        let decision = TimelineItem(
            id: "d-1",
            kind: "mail_received",
            at: ISO8601Date.parse("2026-12-28T11:00:00Z")!,
            title: "The change freeze will end on 5 January",
            person: TimelinePerson(name: "Platform team", address: "platform@example.com"),
            ref: "msg-1"
        )
        let meeting = TimelineItem(
            id: "m-1",
            kind: "mail_received",
            at: ISO8601Date.parse("2026-12-27T09:00:00Z")!,
            title: "Weekly platform review is cancelled",
            person: TimelinePerson(name: "Platform team", address: "platform@example.com"),
            ref: "msg-2"
        )
        await client.configure(
            tasks: TodayPayload(),
            events: [leaveStart, leaveEnd],
            timeline: [decision, meeting]
        )

        let catchUp = CatchUpStore(client: client, now: { now }, calendar: utc)
        await catchUp.load(openAttentionItems: [
            TodayAttentionItem(
                id: "task:1",
                title: "Submit your December timesheet",
                subtitle: "Only 3 billable days logged.",
                dueText: "Due Thursday",
                isUrgent: true,
                messageID: "msg-timesheet",
                sourceKind: .task(taskID: "1")
            )
        ])

        guard case .loaded(let report) = catchUp.phase else {
            Issue.record("Expected loaded CatchUpReport")
            return
        }
        #expect(report.rangeSubtitle.contains("21 to 28 December"))
        #expect(report.rangeSubtitle.contains("leave in your calendar"))
        #expect(report.actionItems.count == 1)
        #expect(report.decisionsMade.map(\.title) == ["The change freeze will end on 5 January"])
        #expect(report.meetingsChanged.map(\.title) == ["Weekly platform review is cancelled"])
    }
}
