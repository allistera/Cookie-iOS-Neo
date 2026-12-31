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

    public static let messages = Endpoint(host: messagesHost, path: "/messages")
    public static let wsTicket = Endpoint(host: notificationsHost, path: "/ws-ticket")
    public static let drafts = Endpoint(host: draftsHost, path: "/drafts")
    public static let send = Endpoint(host: sendHost, path: "/send")
    public static let aiCompose = Endpoint(host: aiHost, path: "/compose", timeoutInterval: 30)

    public static func draft(id: String) -> Endpoint {
        Endpoint(host: draftsHost, path: "/drafts/\(id)")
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

    public static func webSocket(ticket: String) -> Endpoint {
        Endpoint(
            scheme: "wss",
            host: notificationsHost,
            path: "/ws",
            queryItems: [URLQueryItem(name: "ticket", value: ticket)]
        )
    }
}
