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
    var completedTaskIDs: [String] = []
    var putCount = 0
    var failWith: APIError?
    var requestedURLs: [URL] = []

    func configure(
        tasks: TodayPayload,
        events: [CalendarEvent],
        timeline: [TimelineItem] = []
    ) {
        self.tasksPayload = tasks
        self.events = events
        self.timeline = timeline
    }

    func setFail(_ error: APIError?) {
        failWith = error
    }

    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if let failWith { throw failWith }
        if let url = endpoint.url { requestedURLs.append(url) }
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
        putCount += 1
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
    @Test(
        "Today builds live availability, next event countdown, attention list, and syncs task completion and persists pause locally"
    )
    @MainActor
    func todayScheduleCompleteAndLocalPause() async {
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

        await store.togglePause()
        #expect(store.isPaused)
        #expect(store.availabilityHeading == "Inbox paused.")
        let reopened = TodayStore(client: client, defaults: defaults, now: { now }, calendar: utc)
        #expect(reopened.pausedAt == now)
        await reopened.togglePause()
        #expect(!reopened.isPaused)
        #expect(TodayStore(client: client, defaults: defaults).pausedAt == nil)
        #expect(await client.putCount == 0)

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

        let suite = "com.cookie.tests.catchup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let catchUp = CatchUpStore(client: client, defaults: defaults, now: { now }, calendar: utc)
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

    @Test("Catch up while away looks back to the last visit, capped at 30 days")
    @MainActor
    func catchUpLooksBackToLastVisit() async {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601Date.parse("2026-12-29T10:00:00Z")!
        let lastVisit = ISO8601Date.parse("2026-12-19T08:00:00Z")!

        let suite = "com.cookie.tests.catchup.lookback.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(ISO8601Date.format(lastVisit), forKey: "cookie.catchUp.lastVisitAt")
        defaults.set(ISO8601Date.format(lastVisit), forKey: "cookie.catchUp.lastSuccessfulAt")

        let client = StubTodayNetwork()
        await client.configure(tasks: TodayPayload(), events: [], timeline: [])

        let catchUp = CatchUpStore(client: client, defaults: defaults, now: { now }, calendar: utc)
        await catchUp.load()

        let urls = await client.requestedURLs
        let calendarURL = urls.first { $0.path == "/calendar-events" }
        let timelineURL = urls.first { $0.path == "/timeline" }
        #expect(calendarURL?.query?.contains("from=2026-12-19") == true)
        #expect(timelineURL?.query?.contains("from=2026-12-19") == true)

        let staleSuite = "com.cookie.tests.catchup.cap.\(UUID().uuidString)"
        let staleDefaults = UserDefaults(suiteName: staleSuite)!
        defer { staleDefaults.removePersistentDomain(forName: staleSuite) }
        let ancient = ISO8601Date.parse("2026-10-01T08:00:00Z")!
        staleDefaults.set(ISO8601Date.format(ancient), forKey: "cookie.catchUp.lastVisitAt")

        let staleClient = StubTodayNetwork()
        await staleClient.configure(tasks: TodayPayload(), events: [], timeline: [])
        let staleCatchUp = CatchUpStore(
            client: staleClient, defaults: staleDefaults, now: { now }, calendar: utc)
        await staleCatchUp.load()
        let staleURLs = await staleClient.requestedURLs
        #expect(staleURLs.contains { $0.query?.contains("from=2026-11-29") == true })
        #expect(staleURLs.contains { $0.query?.contains("from=2026-10-01") == true } == false)
    }
}
