import Foundation

public struct Endpoint: Equatable, Sendable {
    public let scheme: String
    public let host: String
    public let path: String
    public var queryItems: [URLQueryItem]
    public let timeoutInterval: TimeInterval

    public init(
        scheme: String = "https",
        host: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        timeoutInterval: TimeInterval = 60
    ) {
        self.scheme = scheme
        self.host = host
        self.path = path
        self.queryItems = queryItems
        self.timeoutInterval = timeoutInterval
    }

    public var url: URL? {
        guard path.hasPrefix("/") else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }
}

public enum CookieAPIEndpoints {
    public static let emailsHost = "emails-api.infinitywave.online"
    public static let messagesHost = "messages-api.infinitywave.online"
    public static let searchHost = "search-api.infinitywave.online"
    public static let notificationsHost = "notifications-api.infinitywave.online"
    public static let draftsHost = "drafts-api.infinitywave.online"
    public static let sendHost = "send-api.infinitywave.online"
    public static let aiHost = "ai-api.infinitywave.online"
    public static let tasksHost = "tasks-api.infinitywave.online"
    public static let calendarHost = "calendar-api.infinitywave.online"
    public static let automationsHost = "automations-api.infinitywave.online"

    public static let messages = Endpoint(host: messagesHost, path: "/messages")
    public static let wsTicket = Endpoint(host: notificationsHost, path: "/ws-ticket")
    public static let drafts = Endpoint(host: draftsHost, path: "/drafts")
    public static let send = Endpoint(host: sendHost, path: "/send")
    public static let aiCompose = Endpoint(host: aiHost, path: "/compose", timeoutInterval: 30)
    public static let tasks = Endpoint(host: tasksHost, path: "/tasks")
    public static let taskItems = Endpoint(host: tasksHost, path: "/task-items")
    public static let taskItemsTree = Endpoint(
        host: tasksHost,
        path: "/task-items",
        queryItems: [URLQueryItem(name: "view", value: "tree")]
    )
    public static let projects = Endpoint(host: tasksHost, path: "/projects")
    public static let documents = Endpoint(host: tasksHost, path: "/documents")
    public static let documentsMeta = Endpoint(
        host: tasksHost,
        path: "/documents",
        queryItems: [URLQueryItem(name: "view", value: "meta")]
    )
    public static let files = Endpoint(host: tasksHost, path: "/files", timeoutInterval: 120)

    public static func documentsPage(before cursor: String? = nil) -> Endpoint {
        var items = [URLQueryItem(name: "view", value: "page")]
        if let cursor, !cursor.isEmpty {
            items.append(URLQueryItem(name: "before", value: cursor))
        }
        return Endpoint(host: tasksHost, path: "/documents", queryItems: items)
    }

    public static func files(folder: String) -> Endpoint {
        Endpoint(
            host: tasksHost,
            path: "/files",
            queryItems: [URLQueryItem(name: "folder", value: folder)],
            timeoutInterval: 120
        )
    }
    public static let automations = Endpoint(host: automationsHost, path: "/automations")
    public static let calendarEventsBase = Endpoint(host: calendarHost, path: "/calendar-events")

    public static func draft(id: String) -> Endpoint {
        Endpoint(host: draftsHost, path: "/drafts/\(id)")
    }

    public static func todayTasks(date: String) -> Endpoint {
        Endpoint(
            host: tasksHost,
            path: "/tasks",
            queryItems: [URLQueryItem(name: "date", value: date)]
        )
    }

    public static func calendarEvents(from: String, to: String, timeZone: String) -> Endpoint {
        Endpoint(
            host: calendarHost,
            path: "/calendar-events",
            queryItems: [
                URLQueryItem(name: "from", value: from),
                URLQueryItem(name: "to", value: to),
                URLQueryItem(name: "timeZone", value: timeZone),
            ]
        )
    }

    public static func timeline(
        from: String,
        to: String,
        timeZone: String,
        types: [String] = ["mail_received", "mail_sent", "task_created", "task_completed"]
    ) -> Endpoint {
        Endpoint(
            host: searchHost,
            path: "/timeline",
            queryItems: [
                URLQueryItem(name: "from", value: from),
                URLQueryItem(name: "to", value: to),
                URLQueryItem(name: "timeZone", value: timeZone),
                URLQueryItem(name: "types", value: types.joined(separator: ",")),
            ]
        )
    }

    public static func emails(
        segment: MailSegment,
        before cursor: String? = nil,
        limit: Int = 50
    ) -> Endpoint {
        var items = segment.queryItems
        items.append(URLQueryItem(name: "limit", value: String(limit)))
        if let cursor, !cursor.isEmpty {
            items.append(URLQueryItem(name: "before", value: cursor))
        }
        return Endpoint(host: emailsHost, path: "/emails", queryItems: items)
    }

    public static func message(id: String) -> Endpoint {
        Endpoint(
            host: messagesHost,
            path: "/messages",
            queryItems: [
                URLQueryItem(name: "id", value: id),
                URLQueryItem(name: "calendar", value: "deferred"),
            ]
        )
    }

    public static func searchMail(query: String, limit: Int = 25, offset: Int = 0) -> Endpoint {
        Endpoint(
            host: searchHost,
            path: "/search",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "scope", value: "mail"),
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
            ]
        )
    }

    public static func webSocket(user: String, ticket: String) -> Endpoint {
        Endpoint(
            scheme: "wss",
            host: notificationsHost,
            path: "/ws",
            queryItems: [
                URLQueryItem(name: "user", value: user),
                URLQueryItem(name: "ticket", value: ticket),
            ]
        )
    }
}
