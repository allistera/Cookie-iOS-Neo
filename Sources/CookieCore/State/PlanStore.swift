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
    public private(set) var weekEvents: [CalendarEvent] = []
    public var expandedProjectIDs: Set<String> = []
    public var expandedTaskIDs: Set<String> = []
    public var actionError: String?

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

        let letterFormatter = DateFormatter()
        letterFormatter.locale = Locale(identifier: "en_GB")
        letterFormatter.calendar = calendar
        letterFormatter.dateFormat = "EEEEE"

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.dateFormat = "d"

        return (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: monday) else {
                return nil
            }
            let iso = CalendarDayFormat.isoDate(date, calendar: calendar)
            return PlanDayStripItem(
                id: iso,
                date: date,
                weekdayLetter: letterFormatter.string(from: date),
                dayNumber: dayFormatter.string(from: date),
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

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale(identifier: "en_GB")
        weekdayFormatter.calendar = calendar
        weekdayFormatter.dateFormat = "EEEE"

        let openTasks = taskItems.filter { !$0.isCompleted && $0.parentId == nil }
        var sections: [PlanWeekDaySection] = []

        for day in weekDays where day.id >= selectedDayISO || day.id >= todayISO {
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

            let heading: String = if day.id == todayISO {
                "Today"
            } else if day.id == tomorrowISO {
                "Tomorrow"
            } else {
                weekdayFormatter.string(from: day.date)
            }

            sections.append(PlanWeekDaySection(id: day.id, heading: heading, entries: entries))
        }

        return sections
    }

    public var tasksWithoutTime: [PlanTaskItem] {
        let weekISOs = Set(weekDays.map(\.id))
        return taskItems
            .filter { task in
                !task.isCompleted
                    && task.parentId == nil
                    && (task.dueTime == nil || task.dueTime?.isEmpty == true)
                    && (task.dueDate == nil || !weekISOs.contains(task.dueDate ?? ""))
            }
            .sorted { ($0.dueDate ?? "9999-12-31") < ($1.dueDate ?? "9999-12-31") }
    }

    public var projectSections: [ProjectSection] {
        let childrenByParent = Dictionary(grouping: projects.filter { $0.parentId != nil }) { $0.parentId! }
        let topLevel = projects.filter { $0.parentId == nil }.sorted { $0.position < $1.position }

        var sections: [ProjectSection] = []
        var standalone: [ProjectNode] = []

        for parent in topLevel {
            if let children = childrenByParent[parent.id], !children.isEmpty {
                let nodes = children
                    .sorted { $0.position < $1.position }
                    .map { buildProjectNode(for: $0) }
                sections.append(ProjectSection(id: parent.id, title: parent.name, projects: nodes))
            } else {
                standalone.append(buildProjectNode(for: parent))
            }
        }

        if !standalone.isEmpty {
            sections.append(ProjectSection(id: "standalone-projects", title: "Projects", projects: standalone))
        }

        return sections
    }

    public var leafProjects: [TaskProject] {
        let parentIDs = Set(projects.compactMap(\.parentId))
        let leaves = projects.filter { !parentIDs.contains($0.id) }
        return leaves.isEmpty ? projects : leaves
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

        let days = weekDays
        let fromISO = days.first?.id ?? CalendarDayFormat.isoDate(now(), calendar: calendar)
        let toISO = days.last?.id ?? fromISO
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

            projects = projectsResponse.projects
            taskItems = itemsResponse.items
            weekEvents = eventsResponse.events

            if expandedProjectIDs.isEmpty, let firstProject = projectSections.first?.projects.first {
                expandedProjectIDs.insert(firstProject.id)
                if let firstTask = firstProject.tasks.first {
                    expandedTaskIDs.insert(firstTask.id)
                }
            }

            phase = .loaded
        } catch is CancellationError {
            return
        } catch let error as APIError where error.isOffline {
            if projects.isEmpty && taskItems.isEmpty && weekEvents.isEmpty {
                phase = .offline
            } else {
                phase = .loaded
            }
        } catch let error as APIError {
            if projects.isEmpty && taskItems.isEmpty && weekEvents.isEmpty {
                phase = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phase = .loaded
            }
        } catch {
            if projects.isEmpty && taskItems.isEmpty && weekEvents.isEmpty {
                phase = .failed(APIError.transport.userMessage)
            } else {
                actionError = APIError.transport.userMessage
                phase = .loaded
            }
        }
    }

    public func toggleTaskCompletion(_ task: PlanTaskItem) async -> Bool {
        let nextCompleted = !task.isCompleted
        let snapshot = taskItems

        if let index = taskItems.firstIndex(where: { $0.id == task.id }) {
            taskItems[index].completedAt = nextCompleted ? now() : nil
        }

        do {
            let response: PlanTaskItemResponse = try await client.patch(
                CookieAPIEndpoints.taskItems,
                body: UpdateTaskItemRequest(id: task.id, completed: nextCompleted),
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            if let index = taskItems.firstIndex(where: { $0.id == task.id }) {
                taskItems[index] = response.item
            }
            return true
        } catch let error as APIError {
            taskItems = snapshot
            actionError = error.userMessage
            return false
        } catch {
            taskItems = snapshot
            actionError = "Couldn’t update that task. Try again."
            return false
        }
    }

    /// Finds the earliest open working-hours slot (09:00–17:30) over the next
    /// 7 days that doesn't collide with existing calendar events or timed tasks.
    public func findNextAvailableSlot(for task: PlanTaskItem) -> ScheduledSlot? {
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
            let dayStart = iso == todayISO ? max(workStart, Self.roundUp15(nowMinutes + 15)) : workStart
            if dayStart + duration > workEnd { continue }

            let busyIntervals = busyMinutes(on: iso)
            var candidate = dayStart

            for busy in busyIntervals {
                if candidate + duration <= busy.start {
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
        guard let slot = findNextAvailableSlot(for: task) else {
            actionError = "No open working-hours slot found this week."
            return nil
        }

        let snapshot = taskItems
        if let index = taskItems.firstIndex(where: { $0.id == task.id }) {
            taskItems[index].dueDate = slot.dateISO
            taskItems[index].dueTime = slot.startTime
            taskItems[index].durationMinutes = slot.durationMinutes
            taskItems[index].timeZone = calendar.timeZone.identifier
        }

        do {
            let response: PlanTaskItemResponse = try await client.patch(
                CookieAPIEndpoints.taskItems,
                body: UpdateTaskItemRequest(
                    id: task.id,
                    dueDate: slot.dateISO,
                    dueTime: slot.startTime,
                    durationMinutes: slot.durationMinutes,
                    timeZone: calendar.timeZone.identifier
                ),
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            if let index = taskItems.firstIndex(where: { $0.id == task.id }) {
                taskItems[index] = response.item
            }
            return slot
        } catch let error as APIError {
            taskItems = snapshot
            actionError = error.userMessage
            return nil
        } catch {
            taskItems = snapshot
            actionError = "Couldn’t schedule that task. Try again."
            return nil
        }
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

        do {
            let response: PlanTaskItemResponse = try await client.post(
                CookieAPIEndpoints.taskItems,
                body: request,
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            taskItems.append(response.item)
            return true
        } catch let error as APIError {
            actionError = error.userMessage
            return false
        } catch {
            actionError = "Couldn’t add that task. Try again."
            return false
        }
    }

    public func createProject(name: String, parentID: String?) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        do {
            let response: TaskProjectResponse = try await client.post(
                CookieAPIEndpoints.projects,
                body: CreateProjectRequest(name: trimmed, parentId: parentID),
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            projects.append(response.project)
            expandedProjectIDs.insert(response.project.id)
            return true
        } catch let error as APIError {
            actionError = error.userMessage
            return false
        } catch {
            actionError = "Couldn’t create that project. Try again."
            return false
        }
    }

    private func buildProjectNode(for project: TaskProject) -> ProjectNode {
        let projectTasks = taskItems
            .filter { $0.projectId == project.id && $0.parentId == nil }
            .sorted { $0.position < $1.position }
        let parentIDs = Set(projectTasks.map(\.id))
        let subtasks = Dictionary(
            grouping: taskItems.filter { $0.parentId != nil && parentIDs.contains($0.parentId!) }
        ) { $0.parentId! }
        return ProjectNode(project: project, tasks: projectTasks, subtasksByParentID: subtasks)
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
