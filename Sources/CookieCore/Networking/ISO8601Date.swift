import Foundation

public enum ISO8601Date {
    public static func parse(_ text: String) -> Date? {
        CookieDateFormatters.parseISO8601(text)
    }

    public static func format(_ date: Date) -> String {
        CookieDateFormatters.formatISO8601(date)
    }
}

public extension JSONDecoder {
    /// Decodes Workers that emit snake_case keys (`emails`, `messages`, `search`).
    static func cookieAPI() -> JSONDecoder {
        let decoder = cookieCamelCase()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    /// Decodes Workers that emit camelCase keys (`drafts`, `send`, `ai`).
    static func cookieCamelCase() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = ISO8601Date.parse(text) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Not an ISO 8601 date: \(text)"
                )
            }
            return date
        }
        return decoder
    }
}

public extension JSONEncoder {
    /// Encodes request bodies with snake_case keys (`messages`).
    static func cookieAPI() -> JSONEncoder {
        let encoder = cookieCamelCase()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }

    /// Encodes request bodies with camelCase keys (`drafts`, `send`, `ai`).
    static func cookieCamelCase() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ISO8601Date.format(date))
        }
        return encoder
    }
}
