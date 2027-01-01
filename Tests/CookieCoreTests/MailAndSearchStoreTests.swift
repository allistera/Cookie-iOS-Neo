import Foundation
import Testing
#if COOKIE_APP_TESTS
@testable import Cookie
#else
@testable import CookieCore
#endif

private struct SearchResponseWire: Encodable {
    let query: String
    let results: [EmailSummary]
    let estimatedTotalHits: Int
}

private actor StubMailNetworking: MailNetworking {
    var emailsBySegment: [MailSegment: [EmailSummary]] = [:]
    var bodies: [String: MessageBody] = [:]
    var searchResults: [EmailSummary] = []
    var failWith: APIError?
    var recordedPatches: [MessagePatchRequest] = []

    func setFail(_ error: APIError?) { failWith = error }
    func setEmails(_ emails: [EmailSummary], for segment: MailSegment) { emailsBySegment[segment] = emails }
    func setBody(_ body: MessageBody) { bodies[body.id] = body }
    func setSearch(_ emails: [EmailSummary]) { searchResults = emails }

    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if let failWith { throw failWith }
        let encoder = JSONEncoder.cookieAPI()

        if endpoint.path == "/drafts" {
            let data = try JSONEncoder.cookieCamelCase().encode(DraftListResponse(drafts: []))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/emails" {
            let label = endpoint.queryItems.first(where: { $0.name == "label" })?.value
            let segment: MailSegment = switch label {
            case "Newsletters": .feed
            case "Paper Trail": .paperTrail
            default: .needsYou
            }
            let data = try encoder.encode(EmailsPageResponse(emails: emailsBySegment[segment] ?? []))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/messages",
           let id = endpoint.queryItems.first(where: { $0.name == "id" })?.value,
           let body = bodies[id]
        {
            let data = try encoder.encode(body)
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/search" {
            let q = endpoint.queryItems.first(where: { $0.name == "q" })?.value ?? ""
            let data = try encoder.encode(
                SearchResponseWire(query: q, results: searchResults, estimatedTotalHits: searchResults.count)
            )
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
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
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
        if let patch = body as? MessagePatchRequest {
            recordedPatches.append(patch)
        }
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
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.decoding
    }

    func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if let failWith { throw failWith }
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

@Suite("Mail, Detail, and Search Stores")
struct MailAndSearchStoreTests {
    @Test("Feed filters to today's newsletters while offline cache preserves previously loaded mail")
    @MainActor
    func feedFilteringAndOfflineFallback() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CookieMailStoreTest-\(UUID().uuidString)", isDirectory: true)
        let cache = OfflineMailCache(directoryURL: tempDir)
        let client = StubMailNetworking()
        let fixedNow = ISO8601Date.parse("2026-12-29T12:00:00Z")!

        let todayNewsletter = EmailSummary(
            id: "n-today",
            fromName: "Swift Weekly",
            fromAddress: "news@swift.example",
            subject: "Today's issue",
            snippet: "Fresh",
            sentAt: ISO8601Date.parse("2026-12-29T08:00:00Z")!,
            isUnread: true
        )
        let yesterdayNewsletter = EmailSummary(
            id: "n-old",
            fromName: "Swift Weekly",
            fromAddress: "news@swift.example",
            subject: "Old issue",
            snippet: "Yesterday",
            sentAt: ISO8601Date.parse("2026-12-28T08:00:00Z")!,
            isUnread: false
        )
        let sentToday = EmailSummary(
            id: "n-sent",
            fromName: "Allister",
            fromAddress: "allister@example.com",
            subject: "Today's sent newsletter",
            snippet: "Outbound",
            sentAt: ISO8601Date.parse("2026-12-29T09:00:00Z")!,
            isUnread: false,
            isSent: true
        )
        let archivedToday = EmailSummary(
            id: "n-done",
            fromName: "Swift Weekly",
            fromAddress: "news@swift.example",
            subject: "Today's issue after Done",
            snippet: "Still readable",
            sentAt: ISO8601Date.parse("2026-12-29T07:00:00Z")!,
            isUnread: false,
            isArchived: true
        )
        await client.setEmails([todayNewsletter, yesterdayNewsletter, sentToday, archivedToday], for: .feed)

        let store = MailStore(client: client, cache: cache, now: { fixedNow })
        store.selectedSegment = .feed
        await store.refresh(segment: .feed)

        #expect(store.currentEmails.map(\.id) == ["n-today", "n-done"])
        #expect(store.currentPhase == .loaded)

        // Go offline and verify cached data still renders in offline mode.
        await client.setFail(.offline)
        await store.refresh(segment: .feed)
        #expect(store.currentPhase == .offline(hasCachedData: true))
        #expect(store.currentEmails.map(\.id) == ["n-today", "n-done"])

        await cache.clearAll()
    }

    @Test("Opening unread message marks it read and caches body for offline reading")
    @MainActor
    func detailMarksReadAndCachesOfflineBody() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CookieDetailStoreTest-\(UUID().uuidString)", isDirectory: true)
        let cache = OfflineMailCache(directoryURL: tempDir)
        let client = StubMailNetworking()
        let email = EmailSummary(
            id: "msg-42",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "December timesheet",
            snippet: "Submit by 31 December.",
            sentAt: Date(),
            isUnread: true
        )
        let body = MessageBody(
            id: "msg-42",
            subject: "December timesheet",
            bodyHtml: #"<p>Body</p><img src="https://cdn.example/a.png" width="100">"#,
            bodyText: "Body text.",
            threadSummary: "Point one.\nPoint two."
        )
        await client.setBody(body)

        var markedReadCallback: (String, Bool)?
        let detail = MessageDetailStore(
            email: email,
            client: client,
            cache: cache,
            onMarkedRead: { id, unread in markedReadCallback = (id, unread) }
        )
        await detail.load()

        #expect(detail.email.isUnread == false)
        #expect(markedReadCallback?.0 == "msg-42")
        #expect(markedReadCallback?.1 == false)
        #expect(detail.keyPoints == ["Point one.", "Point two."])
        #expect(detail.hasBlockedRemoteImages == true)

        detail.showRemoteImages()
        #expect(detail.hasBlockedRemoteImages == false)

        // Open a second detail instance while offline: body loads from encrypted cache.
        await client.setFail(.offline)
        let offlineDetail = MessageDetailStore(email: email, client: client, cache: cache)
        await offlineDetail.load()
        #expect(offlineDetail.bodyPhase == .loaded(body, isFromOfflineCache: true))

        await cache.clearAll()
    }

    @Test("Search falls back to cached emails when offline")
    @MainActor
    func searchOfflineFallback() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CookieSearchStoreTest-\(UUID().uuidString)", isDirectory: true)
        let cache = OfflineMailCache(directoryURL: tempDir)
        let client = StubMailNetworking()
        let saved = EmailSummary(
            id: "msg-timesheet",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "December timesheet approval",
            snippet: "Submit by 31 December.",
            sentAt: Date(),
            isUnread: false
        )
        await cache.saveEmails([saved], for: .needsYou)
        await client.setFail(.offline)

        let search = SearchStore(client: client, cache: cache)
        search.query = "timesheet"
        await search.searchImmediately()

        #expect(search.phase == .loaded(isOfflineResults: true))
        #expect(search.results.map(\.id) == ["msg-timesheet"])

        await cache.clearAll()
    }
}
