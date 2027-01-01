import Foundation
import Observation

@MainActor
@Observable
public final class PlanStore {
    public enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case offline
        case failed(String)
    }

    public var selectedSegment: PlanSegment = .week
    public var selectedDayISO: String
    public private(set) var phase: Phase = .idle
    public private(set) var projects: [TaskProject] = []
    public private(set) var taskItems: [PlanTaskItem] = []
    public private(set) var taskItemsComplete = true
    public private(set) var weekEvents: [CalendarEvent] = []
    public var expandedProjectIDs: Set<String> = []
    public var expandedTaskIDs: Set<String> = []
    public var actionError: String?

    private var calendarThrough: String?
    private var needsRefresh = false
    private var pendingTaskIDs: Set<String> = []
    private var sessionID = UUID()
    private var refreshID = UUID()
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
        self.selectedDayISO = CalendarDayFormat.isoDate(now(), calendar: calendar)
    }

    public var weekDays: [PlanDayStripItem] {
        let current = now()
        let monday = startOfMondayWeek(for: current)
        let todayISO = CalendarDayFormat.isoDate(current, calendar: calendar)

        return (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: monday) else {
                return nil
            }
            let iso = CalendarDayFormat.isoDate(date, calendar: calendar)
            return PlanDayStripItem(
                id: iso,
                date: date,
                weekdayLetter: CookieDateFormatters.format(date, dateFormat: "EEEEE", calendar: calendar),
                dayNumber: CookieDateFormatters.format(date, dateFormat: "d", calendar: calendar),
                isToday: iso == todayISO
            )
        }
    }

    public var weekDaySections: [PlanWeekDaySection] {
        let current = now()
        let todayISO = CalendarDayFormat.isoDate(current, calendar: calendar)
        let tomorrowISO = CalendarDayFormat.isoDate(
            calendar.date(byAdding: .day, value: 1, to: current) ?? current,
            calendar: calendar
        )

        let openTasks = taskItems.filter { !$0.isCompleted && $0.parentId == nil }
        var sections: [PlanWeekDaySection] = []

        for day in weekDays where day.id >= selectedDayISO {
            var entries: [PlanWeekEntry] = []

            for event in weekEvents where event.date == day.id {
                let minutes = Self.minutesFromTime(event.start)
                entries.append(
                    PlanWeekEntry(
                        id: "event:\(event.id)",
                        dateISO: day.id,
                        timeLabel: event.allDay ? "All day" : (event.start ?? "All day"),
                        sortMinutes: event.allDay ? -1 : minutes,
                        title: event.title,
                        kind: event.allDay ? .deadline : .event
                    )
                )
            }

            for task in openTasks where task.dueDate == day.id {
                if let time = task.dueTime, !time.isEmpty {
                    entries.append(
                        PlanWeekEntry(
                            id: "task:\(task.id)",
                            dateISO: day.id,
                            timeLabel: time,
                            sortMinutes: Self.minutesFromTime(time),
                            title: task.content,
                            kind: .scheduledTask
                        )
                    )
                } else {
                    entries.append(
                        PlanWeekEntry(
                            id: "deadline:\(task.id)",
                            dateISO: day.id,
                            timeLabel: "All day",
                            sortMinutes: -1,
                            title: task.content,
                            kind: .deadline
                        )
                    )
                }
            }

            guard !entries.isEmpty else { continue }
            entries.sort { $0.sortMinutes < $1.sortMinutes }

            let heading: String =
                if day.id == todayISO {
                    "Today"
                } else if day.id == tomorrowISO {
                    "Tomorrow"
                } else {
                    CookieDateFormatters.format(day.date, dateFormat: "EEEE", calendar: calendar)
                }

            sections.append(PlanWeekDaySection(id: day.id, heading: heading, entries: entries))
        }

        return sections
    }

    public var tasksWithoutTime: [PlanTaskItem] {
        return
            taskItems
            .filter { task in
                !task.isCompleted
                    && task.parentId == nil
                    && (task.dueTime == nil || task.dueTime?.isEmpty == true)
            }
            .sorted { ($0.dueDate ?? "9999-12-31") < ($1.dueDate ?? "9999-12-31") }
    }

    public private(set) var projectSections: [ProjectSection] = []

    private func rebuildProjects() {
        let children = Dictionary(grouping: projects.sorted { $0.position < $1.position }, by: \.parentId)
        let tasks = Dictionary(grouping: taskItems.filter { $0.parentId == nil }, by: \.projectId)
        let subtasks = Dictionary(grouping: taskItems.filter { $0.parentId != nil }, by: \.parentId)
        func node(_ project: TaskProject, depth: Int = 0) -> ProjectNode {
            let roots = (tasks[project.id] ?? []).sorted { $0.position < $1.position }
            var descendants: [String: [PlanTaskItem]] = [:]
            var queue = roots.map(\.id)
            while let id = queue.popLast() {
                guard descendants[id] == nil, let items = subtasks[id] else { continue }
                descendants[id] = items.sorted { $0.position < $1.position }
                queue.append(contentsOf: items.map(\.id))
            }
            return ProjectNode(project: project, depth: depth, tasks: roots, subtasksByParentID: descendants)
        }

        var sections: [ProjectSection] = []
        var standalone: [ProjectNode] = []
        for root in children[nil] ?? [] {
            guard let direct = children[root.id] else {
                standalone.append(node(root))
                continue
            }
            var nodes: [ProjectNode] = tasks[root.id] == nil ? [] : [node(root)]
            var pending = direct.reversed().map { ($0, 0) }
            while let (project, depth) = pending.popLast() {
                nodes.append(node(project, depth: depth))
                if let nested = children[project.id] {
                    pending.append(contentsOf: nested.reversed().map { ($0, depth + 1) })
                }
            }
            sections.append(ProjectSection(id: root.id, title: root.name, projects: nodes))
        }
        if !standalone.isEmpty {
            sections.append(ProjectSection(id: "standalone-projects", title: "Projects", projects: standalone))
        }
        projectSections = sections
    }

    public var leafProjects: [TaskProject] {
        let parentIDs = Set(projects.compactMap(\.parentId))
        let leaves = projects.filter { !parentIDs.contains($0.id) }
        return leaves.isEmpty ? projects : leaves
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

        needsRefresh = false
        calendarThrough = nil
        let days = weekDays
        let fromISO = days.first?.id ?? CalendarDayFormat.isoDate(now(), calendar: calendar)
        let lastSearchDay = calendar.date(byAdding: .day, value: 6, to: now()) ?? now()
        let toISO = CalendarDayFormat.isoDate(lastSearchDay, calendar: calendar)
        let tz = calendar.timeZone.identifier

        do {
            async let projectsTask: TaskProjectsResponse = client.get(
                CookieAPIEndpoints.projects,
                decoder: .cookieCamelCase()
            )
            async let itemsTask: PlanTaskItemsResponse = client.get(
                CookieAPIEndpoints.taskItemsTree,
                decoder: .cookieCamelCase()
            )
            async let eventsTask: CalendarEventsResponse = client.get(
                CookieAPIEndpoints.calendarEvents(from: fromISO, to: toISO, timeZone: tz),
                decoder: .cookieCamelCase()
            )

            let (projectsResponse, itemsResponse, eventsResponse) = try await (
                projectsTask, itemsTask, eventsTask
            )

            try Task.checkCancellation()
            guard request == refreshID else { return }
            projects = projectsResponse.projects
            taskItems = itemsResponse.items
            taskItemsComplete = itemsResponse.isComplete
            weekEvents = eventsResponse.events
            if !eventsResponse.truncated && eventsResponse.googleError == nil {
                calendarThrough = toISO
            }
            rebuildProjects()

            if expandedProjectIDs.isEmpty, let firstProject = projectSections.first?.projects.first {
                expandedProjectIDs.insert(firstProject.id)
                if let firstTask = firstProject.tasks.first {
                    expandedTaskIDs.insert(firstTask.id)
                }
            }

            phase = .loaded
        } catch is CancellationError {
            guard request == refreshID else { return }
            if phase == .loading { phase = .idle }
            return
        } catch let error as APIError where error.isOffline {
            guard request == refreshID else { return }
            if projects.isEmpty && taskItems.isEmpty && weekEvents.isEmpty {
                phase = .offline
            } else {
                phase = .loaded
            }
        } catch let error as APIError {
            guard request == refreshID else { return }
            if projects.isEmpty && taskItems.isEmpty && weekEvents.isEmpty {
                phase = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phase = .loaded
            }
        } catch {
            guard request == refreshID else { return }
            if projects.isEmpty && taskItems.isEmpty && weekEvents.isEmpty {
                phase = .failed(APIError.transport.userMessage)
            } else {
                actionError = APIError.transport.userMessage
                phase = .loaded
            }
        }
    }

    public func toggleTaskCompletion(_ task: PlanTaskItem) async -> Bool {
        let completing = !task.isCompleted
        let advances = completing && task.recurrence != nil
        let request = UpdateTaskItemRequest(
            id: task.id, completed: completing,
            today: advances ? CalendarDayFormat.isoDate(now(), calendar: calendar) : nil,
            expectedDueDate: advances ? task.dueDate : nil
        )
        return await updateTask(request) { row in
            row.completedAt = completing ? now() : nil
        }
    }

    private func updateTask(_ request: UpdateTaskItemRequest, edit: (inout PlanTaskItem) -> Void) async -> Bool {
        let id = request.id
        guard let index = taskItems.firstIndex(where: { $0.id == id }),
            pendingTaskIDs.insert(id).inserted
        else { return false }
        let session = sessionID
        defer { if sessionID == session { pendingTaskIDs.remove(id) } }
        let previous = taskItems[index]
        edit(&taskItems[index])
        let optimistic = taskItems[index]
        rebuildProjects()
        do {
            let response: PlanTaskItemResponse = try await client.patch(
                CookieAPIEndpoints.taskItems, body: request,
                encoder: .cookieCamelCase(), decoder: .cookieCamelCase()
            )
            guard session == sessionID, let current = taskItems.firstIndex(where: { $0.id == id }) else { return false }
            taskItems[current] = response.item
            rebuildProjects()
            return true
        } catch {
            guard session == sessionID else { return false }
            if let current = taskItems.firstIndex(of: optimistic) {
                taskItems[current] = previous
                rebuildProjects()
            }
            actionError = (error as? APIError ?? .transport).userMessage
            return false
        }
    }

    /// Finds the earliest open working-hours slot (09:00–17:30) over the next
    /// 7 days that doesn't collide with existing calendar events or timed tasks.
    public func findNextAvailableSlot(for task: PlanTaskItem) -> ScheduledSlot? {
        guard taskItemsComplete else { return nil }
        let duration = max(task.durationMinutes ?? 30, 15)
        let current = now()
        let todayISO = CalendarDayFormat.isoDate(current, calendar: calendar)
        let nowMinutes = calendar.component(.hour, from: current) * 60 + calendar.component(.minute, from: current)
        let workStart = 9 * 60
        let workEnd = 17 * 60 + 30

        for offset in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: current) else { continue }
            let weekday = calendar.component(.weekday, from: date)
            if weekday == 1 || weekday == 7 { continue }

            let iso = CalendarDayFormat.isoDate(date, calendar: calendar)
            guard let calendarThrough, iso <= calendarThrough else { return nil }
            let dayStart = iso == todayISO ? max(workStart, Self.roundUp15(nowMinutes + 15)) : workStart
            if dayStart + duration > workEnd { continue }

            let busyIntervals = busyMinutes(on: iso)
            var candidate = dayStart

            for busy in busyIntervals {
                if candidate + duration <= min(busy.start, workEnd) {
                    return ScheduledSlot(
                        dateISO: iso,
                        startTime: Self.formatTime(minutes: candidate),
                        durationMinutes: duration
                    )
                }
                if busy.end > candidate {
                    candidate = Self.roundUp15(busy.end)
                }
            }

            if candidate + duration <= workEnd {
                return ScheduledSlot(
                    dateISO: iso,
                    startTime: Self.formatTime(minutes: candidate),
                    durationMinutes: duration
                )
            }
        }
        return nil
    }

    public func scheduleWithFoundTime(_ task: PlanTaskItem) async -> ScheduledSlot? {
        guard taskItemsComplete else {
            actionError = "The full task list isn’t available. Refresh Plan before scheduling."
            return nil
        }
        guard let end = calendar.date(byAdding: .day, value: 6, to: now()),
            let calendarThrough, CalendarDayFormat.isoDate(end, calendar: calendar) <= calendarThrough
        else {
            actionError = "The full calendar isn’t available. Refresh Plan before scheduling."
            return nil
        }
        guard let slot = findNextAvailableSlot(for: task) else {
            actionError = "No open working-hours slot found this week."
            return nil
        }

        let request = UpdateTaskItemRequest(
            id: task.id, dueDate: slot.dateISO, dueTime: slot.startTime,
            durationMinutes: slot.durationMinutes, timeZone: calendar.timeZone.identifier
        )
        let success = await updateTask(request) { row in
            row.dueDate = slot.dateISO
            row.dueTime = slot.startTime
            row.durationMinutes = slot.durationMinutes
            row.timeZone = calendar.timeZone.identifier
        }
        return success ? slot : nil
    }

    public func createTask(
        title: String,
        projectID: String?,
        dueDate: Date?,
        dueTime: String?
    ) async -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let dueISO = dueDate.map { CalendarDayFormat.isoDate($0, calendar: calendar) }
        let request = CreateTaskItemRequest(
            content: trimmed,
            projectId: projectID,
            dueDate: dueISO,
            dueTime: dueTime,
            durationMinutes: dueTime != nil ? 30 : nil,
            timeZone: dueTime != nil ? calendar.timeZone.identifier : nil
        )

        let session = sessionID
        do {
            let response: PlanTaskItemResponse = try await client.post(
                CookieAPIEndpoints.taskItems,
                body: request,
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            guard session == sessionID else { return false }
            taskItems.removeAll { $0.id == response.item.id }
            taskItems.append(response.item)
            rebuildProjects()
            return true
        } catch let error as APIError {
            guard session == sessionID else { return false }
            actionError = error.userMessage
            return false
        } catch {
            guard session == sessionID else { return false }
            actionError = "Couldn’t add that task. Try again."
            return false
        }
    }

    public func createProject(name: String, parentID: String?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let session = sessionID
        do {
            let response: TaskProjectResponse = try await client.post(
                CookieAPIEndpoints.projects,
                body: CreateProjectRequest(name: trimmed, parentId: parentID),
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            guard session == sessionID else { return false }
            projects.removeAll { $0.id == response.project.id }
            projects.append(response.project)
            rebuildProjects()
            expandedProjectIDs.insert(response.project.id)
            return true
        } catch let error as APIError {
            guard session == sessionID else { return false }
            actionError = error.userMessage
            return false
        } catch {
            guard session == sessionID else { return false }
            actionError = "Couldn’t create that project. Try again."
            return false
        }
    }

    public func resetForSignOut() {
        sessionID = UUID()
        refreshID = UUID()
        phase = .idle
        projects = []
        taskItems = []
        taskItemsComplete = true
        weekEvents = []
        projectSections = []
        pendingTaskIDs.removeAll()
        calendarThrough = nil
        needsRefresh = false
        expandedProjectIDs.removeAll()
        expandedTaskIDs.removeAll()
        actionError = nil
        selectedDayISO = CalendarDayFormat.isoDate(now(), calendar: calendar)
    }

    private func startOfMondayWeek(for date: Date) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay)
        let daysSinceMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysSinceMonday, to: startOfDay) ?? startOfDay
    }

    private func busyMinutes(on iso: String) -> [(start: Int, end: Int)] {
        var intervals: [(start: Int, end: Int)] = []
        for event in weekEvents where event.date == iso && !event.allDay {
            let start = Self.minutesFromTime(event.start)
            intervals.append((start: start, end: start + max(event.duration ?? 30, 15)))
        }
        for task in taskItems where !task.isCompleted && task.dueDate == iso {
            guard let dueTime = task.dueTime, !dueTime.isEmpty else { continue }
            let start = Self.minutesFromTime(dueTime)
            intervals.append((start: start, end: start + max(task.durationMinutes ?? 30, 15)))
        }
        return intervals.sorted { $0.start < $1.start }
    }

    private static func minutesFromTime(_ time: String?) -> Int {
        guard let time else { return 0 }
        let parts = time.split(separator: ":")
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else {
            return 0
        }
        return hour * 60 + minute
    }

    private static func roundUp15(_ minutes: Int) -> Int {
        ((minutes + 14) / 15) * 15
    }

    private static func formatTime(minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
