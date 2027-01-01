import Foundation
import Testing
#if COOKIE_APP_TESTS
@testable import Cookie
#else
@testable import CookieCore
#endif

private actor StubPlanNetwork: MailNetworking {
    var projects: [TaskProject] = []
    var items: [PlanTaskItem] = []
    var events: [CalendarEvent] = []
    var patchedUpdates: [UpdateTaskItemRequest] = []
    var truncated: Bool?
    var omitTruncated = true

    func configure(projects: [TaskProject], items: [PlanTaskItem], events: [CalendarEvent]) {
        self.projects = projects
        self.items = items
        self.events = events
    }

    func setTruncated(_ truncated: Bool?, omit: Bool) {
        self.truncated = truncated
        self.omitTruncated = omit
    }

    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        let camel = JSONEncoder.cookieCamelCase()
        if endpoint.path == "/projects" {
            let data = try camel.encode(TaskProjectsResponse(projects: projects))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/task-items" {
            let payload = PlanTaskItemsResponse(
                items: items,
                truncated: omitTruncated ? nil : truncated
            )
            let data = try camel.encode(payload)
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/calendar-events" {
            let data = try camel.encode(CalendarEventsResponse(events: events))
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
        let camel = JSONEncoder.cookieCamelCase()
        if endpoint.path == "/task-items", let req = body as? CreateTaskItemRequest {
            let created = PlanTaskItem(
                id: "new-task-1",
                projectId: req.projectId,
                content: req.content,
                dueDate: req.dueDate,
                dueTime: req.dueTime
            )
            items.append(created)
            let data = try camel.encode(PlanTaskItemResponse(item: created))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/projects", let req = body as? CreateProjectRequest {
            let created = TaskProject(id: "new-proj-1", parentId: req.parentId, name: req.name)
            projects.append(created)
            let data = try camel.encode(TaskProjectResponse(project: created))
            return try decoder.decode(Response.self, from: data)
        }
        throw APIError.server(status: 404)
    }

    func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if endpoint.path == "/task-items", let req = body as? UpdateTaskItemRequest {
            patchedUpdates.append(req)
            if let index = items.firstIndex(where: { $0.id == req.id }) {
                if let completed = req.completed {
                    items[index].completedAt = completed ? Date() : nil
                }
                if let dueDate = req.dueDate { items[index].dueDate = dueDate }
                if let dueTime = req.dueTime { items[index].dueTime = dueTime }
                if let duration = req.durationMinutes { items[index].durationMinutes = duration }
                let data = try JSONEncoder.cookieCamelCase().encode(PlanTaskItemResponse(item: items[index]))
                return try decoder.decode(Response.self, from: data)
            }
        }
        throw APIError.server(status: 404)
    }

    func put<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        throw APIError.server(status: 404)
    }

    func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        throw APIError.server(status: 404)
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

@Suite("Plan Week and Projects")
struct PlanStoreTests {
    @Test("Week groups events, timed tasks, and deadlines, and Find a time avoids busy blocks")
    @MainActor
    func weekScheduleAndFindTime() async {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        // Tuesday 29 December 2026 at 09:00 UTC.
        let now = ISO8601Date.parse("2026-12-29T09:00:00Z")!

        let client = StubPlanNetwork()
        let busyMorning = CalendarEvent(
            id: "e-1",
            title: "Morning standup",
            date: "2026-12-29",
            start: "09:15",
            duration: 45,
            allDay: false
        )
        let timedTask = PlanTaskItem(
            id: "t-1",
            content: "Submit December timesheet",
            dueDate: "2026-12-30",
            dueTime: "10:00",
            durationMinutes: 30
        )
        let unscheduled = PlanTaskItem(
            id: "t-unscheduled",
            content: "Renew allisterantosik.com",
            dueDate: "2027-01-20"
        )
        await client.configure(projects: [], items: [timedTask, unscheduled], events: [busyMorning])

        let store = PlanStore(client: client, now: { now }, calendar: utc)
        await store.refresh()

        #expect(store.phase == .loaded)
        #expect(store.weekDays.count == 7)
        #expect(store.weekDaySections.map(\.heading) == ["Today", "Tomorrow"])
        #expect(store.tasksWithoutTime.map(\.id) == ["t-unscheduled"])

        // Selecting Tomorrow in the 7-day strip filters sections starting from Tomorrow.
        store.selectedDayISO = "2026-12-30"
        #expect(store.weekDaySections.map(\.heading) == ["Tomorrow"])
        store.selectedDayISO = "2026-12-29"

        // Find a time skips 09:15–10:00 standup and schedules at 10:00 today.
        let slot = await store.scheduleWithFoundTime(unscheduled)
        #expect(slot?.dateISO == "2026-12-29")
        #expect(slot?.startTime == "10:00")
        #expect(store.tasksWithoutTime.isEmpty)
        let patches = await client.patchedUpdates
        #expect(patches.last?.id == "t-unscheduled")
        #expect(patches.last?.dueTime == "10:00")
    }

    @Test("Projects groups child projects under spaces, computes progress, and syncs task completion")
    @MainActor
    func projectsHierarchyAndCompletion() async {
        let client = StubPlanNetwork()
        let work = TaskProject(id: "sec-work", parentId: nil, name: "Work", position: 0)
        let admin = TaskProject(id: "proj-admin", parentId: "sec-work", name: "Admin", position: 0)
        let parentTask = PlanTaskItem(id: "t-parent", projectId: "proj-admin", content: "Submit timesheet")
        let subTask = PlanTaskItem(
            id: "t-sub",
            projectId: "proj-admin",
            parentId: "t-parent",
            content: "Add missing days"
        )
        await client.configure(projects: [work, admin], items: [parentTask, subTask], events: [])

        let store = PlanStore(client: client)
        await store.refresh()

        #expect(store.projectSections.count == 1)
        #expect(store.projectSections[0].title == "Work")
        #expect(store.projectSections[0].projects[0].project.name == "Admin")
        #expect(store.projectSections[0].projects[0].progressLabel == "0 of 2 done")

        let toggled = await store.toggleTaskCompletion(subTask)
        #expect(toggled == true)
        #expect(store.projectSections[0].projects[0].progressLabel == "1 of 2 done")
    }

    @Test("Plan treats a truncated tree, or 5000 tasks without a flag, as incomplete")
    @MainActor
    func truncatedTaskTreeIsIncomplete() async {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = ISO8601Date.parse("2026-12-29T09:00:00Z")!
        let task = PlanTaskItem(id: "t-1", content: "Review", dueDate: "2026-12-30")

        let truncatedClient = StubPlanNetwork()
        await truncatedClient.configure(projects: [], items: [task], events: [])
        await truncatedClient.setTruncated(true, omit: false)
        let truncatedStore = PlanStore(client: truncatedClient, now: { now }, calendar: utc)
        await truncatedStore.refresh()
        #expect(truncatedStore.taskItemsComplete == false)
        #expect(truncatedStore.findNextAvailableSlot(for: task) == nil)

        let cappedItems = (0..<PlanTaskItemsResponse.treeTaskCap).map { index in
            PlanTaskItem(id: "cap-\(index)", content: "Task \(index)")
        }
        let cappedClient = StubPlanNetwork()
        await cappedClient.configure(projects: [], items: cappedItems, events: [])
        let cappedStore = PlanStore(client: cappedClient, now: { now }, calendar: utc)
        await cappedStore.refresh()
        #expect(cappedStore.taskItems.count == PlanTaskItemsResponse.treeTaskCap)
        #expect(cappedStore.taskItemsComplete == false)

        let completeClient = StubPlanNetwork()
        await completeClient.configure(projects: [], items: [task], events: [])
        await completeClient.setTruncated(false, omit: false)
        let completeStore = PlanStore(client: completeClient, now: { now }, calendar: utc)
        await completeStore.refresh()
        #expect(completeStore.taskItemsComplete)
    }
}
