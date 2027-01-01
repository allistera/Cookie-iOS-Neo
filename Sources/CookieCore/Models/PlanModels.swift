import Foundation

public enum PlanSegment: String, CaseIterable, Identifiable, Sendable {
    case week
    case projects

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .week: "Week"
        case .projects: "Projects"
        }
    }
}

public struct TaskProject: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let parentId: String?
    public let name: String
    public let description: String?
    public let isFavorite: Bool
    public let position: Double
    public let taskCount: Int

    public init(
        id: String,
        parentId: String? = nil,
        name: String,
        description: String? = nil,
        isFavorite: Bool = false,
        position: Double = 0,
        taskCount: Int = 0
    ) {
        self.id = id
        self.parentId = parentId
        self.name = name
        self.description = description
        self.isFavorite = isFavorite
        self.position = position
        self.taskCount = taskCount
    }

    private enum CodingKeys: String, CodingKey {
        case id, parentId, name, description, isFavorite, position, taskCount
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        parentId = try container.decodeIfPresent(String.self, forKey: .parentId)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Project"
        description = try container.decodeIfPresent(String.self, forKey: .description)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        position = try container.decodeIfPresent(Double.self, forKey: .position) ?? 0
        taskCount = try container.decodeIfPresent(Int.self, forKey: .taskCount) ?? 0
    }
}

public struct TaskProjectsResponse: Codable, Equatable, Sendable {
    public let projects: [TaskProject]

    public init(projects: [TaskProject]) {
        self.projects = projects
    }
}

public struct TaskProjectResponse: Codable, Equatable, Sendable {
    public let project: TaskProject

    public init(project: TaskProject) {
        self.project = project
    }
}

public struct PlanTaskItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let kind: String
    public let projectId: String?
    public let parentId: String?
    public var content: String
    public var description: String?
    public var dueDate: String?
    public var dueTime: String?
    public var durationMinutes: Int?
    public var timeZone: String?
    public var priority: Int?
    public var position: Double
    public var completedAt: Date?
    public let recurrence: String?

    public var isCompleted: Bool {
        completedAt != nil
    }

    public init(
        id: String,
        kind: String = "task",
        projectId: String? = nil,
        parentId: String? = nil,
        content: String,
        description: String? = nil,
        dueDate: String? = nil,
        dueTime: String? = nil,
        durationMinutes: Int? = nil,
        timeZone: String? = nil,
        priority: Int? = nil,
        position: Double = 0,
        completedAt: Date? = nil,
        recurrence: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.projectId = projectId
        self.parentId = parentId
        self.content = content
        self.description = description
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.durationMinutes = durationMinutes
        self.timeZone = timeZone
        self.priority = priority
        self.position = position
        self.completedAt = completedAt
        self.recurrence = recurrence
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, projectId, parentId, content, description
        case dueDate, dueTime, durationMinutes, timeZone, priority, position, completedAt, recurrence
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "task"
        projectId = try container.decodeIfPresent(String.self, forKey: .projectId)
        parentId = try container.decodeIfPresent(String.self, forKey: .parentId)
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        description = try container.decodeIfPresent(String.self, forKey: .description)
        dueDate = try container.decodeIfPresent(String.self, forKey: .dueDate)
        dueTime = try container.decodeIfPresent(String.self, forKey: .dueTime)
        durationMinutes = try container.decodeIfPresent(Int.self, forKey: .durationMinutes)
        timeZone = try container.decodeIfPresent(String.self, forKey: .timeZone)
        priority = try container.decodeIfPresent(Int.self, forKey: .priority)
        position = try container.decodeIfPresent(Double.self, forKey: .position) ?? 0
        recurrence = try container.decodeIfPresent(String.self, forKey: .recurrence)
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
    }
}

public struct PlanTaskItemsResponse: Codable, Equatable, Sendable {
    public static let treeTaskCap = 5000

    public let items: [PlanTaskItem]
    public let truncated: Bool?
    public let truncatedWasPresent: Bool

    public init(items: [PlanTaskItem], truncated: Bool? = nil) {
        self.items = items
        self.truncated = truncated
        self.truncatedWasPresent = truncated != nil
    }

    /// The tree is complete only when the Worker says so, or when a missing
    /// flag still returned fewer than the silent 5,000-task cap.
    public var isComplete: Bool {
        if truncated == true { return false }
        if truncatedWasPresent { return truncated != true }
        return items.count < Self.treeTaskCap
    }

    private enum CodingKeys: String, CodingKey {
        case items, truncated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? container.decodeIfPresent([PlanTaskItem].self, forKey: .items)) ?? []
        truncatedWasPresent = container.contains(.truncated)
        truncated = try container.decodeIfPresent(Bool.self, forKey: .truncated)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        if truncatedWasPresent {
            try container.encodeIfPresent(truncated, forKey: .truncated)
        }
    }
}

public struct PlanTaskItemResponse: Codable, Equatable, Sendable {
    public let item: PlanTaskItem

    public init(item: PlanTaskItem) {
        self.item = item
    }
}

public struct CreateTaskItemRequest: Encodable, Equatable, Sendable {
    public let content: String
    public let projectId: String?
    public let parentId: String?
    public let dueDate: String?
    public let dueTime: String?
    public let durationMinutes: Int?
    public let timeZone: String?

    public init(
        content: String,
        projectId: String? = nil,
        parentId: String? = nil,
        dueDate: String? = nil,
        dueTime: String? = nil,
        durationMinutes: Int? = nil,
        timeZone: String? = nil
    ) {
        self.content = content
        self.projectId = projectId
        self.parentId = parentId
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.durationMinutes = durationMinutes
        self.timeZone = timeZone
    }
}

public struct UpdateTaskItemRequest: Encodable, Equatable, Sendable {
    public let id: String
    public let completed: Bool?
    public let today: String?
    public let expectedDueDate: String?
    public let dueDate: String?
    public let dueTime: String?
    public let durationMinutes: Int?
    public let timeZone: String?

    public init(
        id: String,
        completed: Bool? = nil,
        today: String? = nil,
        expectedDueDate: String? = nil,
        dueDate: String? = nil,
        dueTime: String? = nil,
        durationMinutes: Int? = nil,
        timeZone: String? = nil
    ) {
        self.id = id
        self.completed = completed
        self.today = today
        self.expectedDueDate = expectedDueDate
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.durationMinutes = durationMinutes
        self.timeZone = timeZone
    }
}

public struct CreateProjectRequest: Encodable, Equatable, Sendable {
    public let name: String
    public let parentId: String?

    public init(name: String, parentId: String? = nil) {
        self.name = name
        self.parentId = parentId
    }
}

public struct PlanDayStripItem: Hashable, Identifiable, Sendable {
    public let id: String
    public let date: Date
    public let weekdayLetter: String
    public let dayNumber: String
    public let isToday: Bool

    public init(id: String, date: Date, weekdayLetter: String, dayNumber: String, isToday: Bool) {
        self.id = id
        self.date = date
        self.weekdayLetter = weekdayLetter
        self.dayNumber = dayNumber
        self.isToday = isToday
    }
}

public struct PlanWeekEntry: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        case event
        case scheduledTask
        case deadline
    }

    public let id: String
    public let dateISO: String
    public let timeLabel: String
    public let sortMinutes: Int
    public let title: String
    public let kind: Kind

    public init(
        id: String,
        dateISO: String,
        timeLabel: String,
        sortMinutes: Int,
        title: String,
        kind: Kind
    ) {
        self.id = id
        self.dateISO = dateISO
        self.timeLabel = timeLabel
        self.sortMinutes = sortMinutes
        self.title = title
        self.kind = kind
    }
}

public struct PlanWeekDaySection: Hashable, Identifiable, Sendable {
    public let id: String
    public let heading: String
    public let entries: [PlanWeekEntry]

    public init(id: String, heading: String, entries: [PlanWeekEntry]) {
        self.id = id
        self.heading = heading
        self.entries = entries
    }
}

public struct ProjectNode: Hashable, Identifiable, Sendable {
    public let id: String
    public let project: TaskProject
    public let depth: Int
    public let tasks: [PlanTaskItem]
    public let subtasksByParentID: [String: [PlanTaskItem]]

    public var completedCount: Int {
        tasks.count(where: \.isCompleted)
            + subtasksByParentID.values.reduce(0) {
                $0 + $1.count(where: \.isCompleted)
            }
    }

    public var totalCount: Int {
        tasks.count + subtasksByParentID.values.reduce(0) { $0 + $1.count }
    }

    public var progressLabel: String {
        "\(completedCount) of \(totalCount) done"
    }

    public init(
        project: TaskProject,
        depth: Int = 0,
        tasks: [PlanTaskItem],
        subtasksByParentID: [String: [PlanTaskItem]]
    ) {
        self.depth = depth
        self.id = project.id
        self.project = project
        self.tasks = tasks
        self.subtasksByParentID = subtasksByParentID
    }
}

public struct ProjectSection: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let projects: [ProjectNode]

    public init(id: String, title: String, projects: [ProjectNode]) {
        self.id = id
        self.title = title
        self.projects = projects
    }
}

public struct ScheduledSlot: Equatable, Sendable {
    public let dateISO: String
    public let startTime: String
    public let durationMinutes: Int

    public init(dateISO: String, startTime: String, durationMinutes: Int) {
        self.dateISO = dateISO
        self.startTime = startTime
        self.durationMinutes = durationMinutes
    }
}
