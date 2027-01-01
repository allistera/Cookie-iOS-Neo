import Foundation

public enum APIError: Error, Equatable, Sendable {
    case invalidRequest
    case unauthorised
    case offline
    case transport
    case server(status: Int)
    case decoding

    public var isOffline: Bool {
        self == .offline
    }

    public var userMessage: String {
        switch self {
        case .offline:
            "You appear to be offline."
        case .unauthorised:
            "Your session expired. Sign in again to continue."
        case .server(let status) where status >= 500:
            "Cookie is temporarily unavailable. Try again shortly."
        case .server:
            "Cookie couldn’t complete that request."
        case .transport, .decoding, .invalidRequest:
            "Couldn’t connect to Cookie. Try again."
        }
    }
}

public struct EmptyResponse: Decodable, Equatable, Sendable {
    public init() {}
}

public struct TokenProvider: Sendable {
    public let current: @Sendable () async throws -> String
    public let renewed: @Sendable () async throws -> String
    public let generation: @Sendable () async -> UInt64
    public let invalidateIfCurrent: @Sendable (UInt64) async -> Void

    public init(
        current: @escaping @Sendable () async throws -> String,
        renewed: @escaping @Sendable () async throws -> String,
        invalidate: @escaping @Sendable () async -> Void,
        generation: @escaping @Sendable () async -> UInt64 = { 0 },
        invalidateIfCurrent: (@Sendable (UInt64) async -> Void)? = nil
    ) {
        self.current = current
        self.renewed = renewed
        self.generation = generation
        self.invalidateIfCurrent = invalidateIfCurrent ?? { _ in await invalidate() }
    }
}

public protocol MailNetworking: Sendable {
    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response

    func post<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response

    func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response

    func put<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response

    func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response

    func uploadMultipart<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        fileData: Data,
        filename: String,
        mimeType: String,
        extraFields: [String: String],
        decoder: JSONDecoder
    ) async throws -> Response
}

extension MailNetworking {
    public func get<Response: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> Response {
        try await get(endpoint, decoder: .cookieAPI())
    }

    public func post<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body
    ) async throws -> Response {
        try await post(endpoint, body: body, encoder: .cookieAPI(), decoder: .cookieAPI())
    }

    public func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body
    ) async throws -> Response {
        try await patch(endpoint, body: body, encoder: .cookieAPI(), decoder: .cookieAPI())
    }

    public func put<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body
    ) async throws -> Response {
        try await put(endpoint, body: body, encoder: .cookieAPI(), decoder: .cookieAPI())
    }

    public func delete<Response: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> Response {
        try await delete(endpoint, decoder: .cookieAPI())
    }

    public func uploadMultipart<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        fileData: Data,
        filename: String,
        mimeType: String,
        extraFields: [String: String] = [:]
    ) async throws -> Response {
        try await uploadMultipart(
            endpoint,
            fileData: fileData,
            filename: filename,
            mimeType: mimeType,
            extraFields: extraFields,
            decoder: .cookieAPI()
        )
    }
}

public struct APIClient: MailNetworking, Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Ephemeral session with URLCache disabled so mail never lands in
    /// unprotected HTTP caches or outlives sign-out.
    public static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private let tokens: TokenProvider
    private let transport: Transport?

    public init(
        tokens: TokenProvider,
        transport: Transport? = nil
    ) {
        self.tokens = tokens
        self.transport = transport
    }

    public func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder = .cookieAPI()
    ) async throws -> Response {
        try await request(endpoint, method: "GET", body: nil, decoder: decoder)
    }

    public func post<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder = .cookieAPI(),
        decoder: JSONDecoder = .cookieAPI()
    ) async throws -> Response {
        try await request(endpoint, method: "POST", body: try encoder.encode(body), decoder: decoder)
    }

    public func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder = .cookieAPI(),
        decoder: JSONDecoder = .cookieAPI()
    ) async throws -> Response {
        try await request(endpoint, method: "PATCH", body: try encoder.encode(body), decoder: decoder)
    }

    public func put<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder = .cookieAPI(),
        decoder: JSONDecoder = .cookieAPI()
    ) async throws -> Response {
        try await request(endpoint, method: "PUT", body: try encoder.encode(body), decoder: decoder)
    }

    public func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder = .cookieAPI()
    ) async throws -> Response {
        try await request(endpoint, method: "DELETE", body: nil, contentType: nil, decoder: decoder)
    }

    public func uploadMultipart<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        fileData: Data,
        filename: String,
        mimeType: String,
        extraFields: [String: String] = [:],
        decoder: JSONDecoder = .cookieAPI()
    ) async throws -> Response {
        let boundary = "CookieBoundary-\(UUID().uuidString)"
        let safeFilename = Self.sanitizedMultipartFilename(filename)
        var body = Data()

        for (key, value) in extraFields.sorted(by: { $0.key < $1.key }) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeFilename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        // Stage the multipart envelope once for the initial upload and a possible 401 retry.
        // Avoid another full-size in-memory copy of the document.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try body.write(to: file, options: [.atomic, .completeFileProtection])
        let handle = try FileHandle(forWritingTo: file)
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: fileData)
            try handle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        return try await request(
            endpoint,
            method: "POST",
            body: nil,
            uploadFile: file,
            contentType: "multipart/form-data; boundary=\(boundary)",
            decoder: decoder
        )
    }

    /// Quoted `filename` values cannot carry quotes, CR, LF, or other
    /// characters that would break the Content-Disposition header.
    public static func sanitizedMultipartFilename(_ filename: String) -> String {
        let stripped = filename.unicodeScalars.filter { scalar in
            if scalar == "\"" || scalar == "\\" || scalar == ";" || scalar == "/" {
                return false
            }
            if CharacterSet.controlCharacters.contains(scalar) { return false }
            if scalar == "\u{2028}" || scalar == "\u{2029}" { return false }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(stripped))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "file" : cleaned
    }

    private func request<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        method: String,
        body: Data?,
        uploadFile: URL? = nil,
        contentType: String? = "application/json",
        decoder: JSONDecoder
    ) async throws -> Response {
        guard endpoint.url != nil else { throw APIError.invalidRequest }

        let requestGeneration = await tokens.generation()
        let currentToken = try await tokens.current()
        try await ensureCurrentGeneration(requestGeneration)

        var (data, status) = try await send(
            endpoint,
            method: method,
            body: body,
            uploadFile: uploadFile,
            contentType: contentType,
            token: currentToken
        )
        try await ensureCurrentGeneration(requestGeneration)

        if status == 401 {
            let renewedToken = try await tokens.renewed()
            try await ensureCurrentGeneration(requestGeneration)
            (data, status) = try await send(
                endpoint,
                method: method,
                body: body,
                uploadFile: uploadFile,
                contentType: contentType,
                token: renewedToken
            )
            try await ensureCurrentGeneration(requestGeneration)
            if status == 401 {
                await tokens.invalidateIfCurrent(requestGeneration)
                throw APIError.unauthorised
            }
        }

        guard (200..<300).contains(status) else {
            throw APIError.server(status: status)
        }

        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        do {
            let decoded = try decoder.decode(Response.self, from: data)
            try await ensureCurrentGeneration(requestGeneration)
            return decoded
        } catch let error as APIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.decoding
        }
    }

    private func send(
        _ endpoint: Endpoint,
        method: String,
        body: Data?,
        uploadFile: URL?,
        contentType: String?,
        token: String
    ) async throws -> (Data, Int) {
        guard let url = endpoint.url else { throw APIError.invalidRequest }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = endpoint.timeoutInterval
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil || uploadFile != nil, let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }

        do {
            let (data, response): (Data, URLResponse)
            if let transport {
                if let uploadFile { request.httpBody = try Data(contentsOf: uploadFile, options: .mappedIfSafe) }
                (data, response) = try await transport(request)
            } else if let uploadFile {
                (data, response) = try await Self.session.upload(for: request, fromFile: uploadFile)
            } else {
                (data, response) = try await Self.session.data(for: request)
            }
            guard let http = response as? HTTPURLResponse else { throw APIError.transport }
            return (data, http.statusCode)
        } catch let error as APIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            if Self.isOfflineError(error) { throw APIError.offline }
            throw APIError.transport
        } catch {
            throw APIError.transport
        }
    }

    private static func isOfflineError(_ error: URLError) -> Bool {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
            .internationalRoamingOff, .cannotFindHost, .cannotConnectToHost, .timedOut:
            true
        default:
            false
        }
    }

    private func ensureCurrentGeneration(_ expected: UInt64) async throws {
        try Task.checkCancellation()
        guard await tokens.generation() == expected else {
            throw APIError.unauthorised
        }
    }
}
