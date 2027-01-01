import Foundation
import Testing

#if COOKIE_APP_TESTS
    @testable import Cookie
#else
    @testable import CookieCore
#endif

@MainActor
private final class MockCredentialsSource: CredentialsSource {
    var hasStoredCredentials = false
    var profile: UserProfile? = UserProfile(name: "Allister", email: "allister@cookie.example")
    var token = "token-1"
    var renewedToken = "token-2"
    var clearCount = 0
    var expiryGate: ResponseGate?

    func storedProfile() -> UserProfile? { profile }
    func signIn() async throws { hasStoredCredentials = true }
    func accessToken() async throws -> String { token }
    func renewedAccessToken() async throws -> String {
        if let expiryGate {
            await expiryGate.hold()
            throw CredentialsFailure.signInRequired
        }
        return renewedToken
    }
    func clear() throws {
        clearCount += 1
        hasStoredCredentials = false
    }
    func endWebSession() async {}
}

private actor CountingCallBox {
    var calls = 0
    var authHeaders: [String?] = []

    func record(header: String?) -> Int {
        calls += 1
        authHeaders.append(header)
        return calls
    }
}

@Suite("Session and API Client")
struct SessionAndAPIClientTests {
    @Test("401 renews token once and retries successfully")
    func renewsOnceOn401() async throws {
        let box = CountingCallBox()
        let tokens = TokenProvider(
            current: { "stale-token" },
            renewed: { "fresh-token" },
            invalidate: {}
        )
        let client = APIClient(tokens: tokens) { request in
            let attempt = await box.record(header: request.value(forHTTPHeaderField: "Authorization"))
            let status = attempt == 1 ? 401 : 200
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: nil,
                headerFields: nil
            )!
            let payload = Data(#"{"emails":[],"next_cursor":null}"#.utf8)
            return (payload, response)
        }

        let page: EmailsPageResponse = try await client.get(CookieAPIEndpoints.emails(segment: .needsYou))
        #expect(page.emails.isEmpty)
        let headers = await box.authHeaders
        #expect(headers == ["Bearer stale-token", "Bearer fresh-token"])
    }

    @Test("Offline URLError maps to APIError.offline")
    func mapsOfflineError() async {
        let tokens = TokenProvider(current: { "tok" }, renewed: { "tok" }, invalidate: {})
        let client = APIClient(tokens: tokens) { _ in
            throw URLError(.notConnectedToInternet)
        }

        await #expect(throws: APIError.offline) {
            let _: EmailsPageResponse = try await client.get(CookieAPIEndpoints.emails(segment: .needsYou))
        }
    }

    @Test("Expired renewal cannot invalidate a new session, and current expiry clears stores once")
    @MainActor
    func delayedRenewalAfterSignIn() async throws {
        let source = MockCredentialsSource()
        source.hasStoredCredentials = true
        let gate = ResponseGate()
        source.expiryGate = gate
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = Session(source: source, defaults: defaults)
        var resets = 0
        session.onSessionEnd = { resets += 1 }
        let renewal = Task { try await session.renewAccessToken() }
        try await gate.waitForRequest()
        await session.signOut()
        await session.signIn()
        let current = session.state
        await gate.release()
        await #expect(throws: APIError.unauthorised) { try await renewal.value }
        #expect(session.state == current)
        #expect(resets == 1)
        await #expect(throws: APIError.unauthorised) { try await session.renewAccessToken() }
        #expect(session.state == .signedOut(notice: "Your session expired. Sign in again."))
        #expect(resets == 2)
        #expect(source.clearCount == 2)
    }

    @Test("Signing out clears credentials and wipes protected offline mail cache")
    @MainActor
    func signOutClearsOfflineCache() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CookieCacheTest-\(UUID().uuidString)", isDirectory: true)
        let cache = OfflineMailCache(directoryURL: tempDir)
        let sample = EmailSummary(
            id: "msg-1",
            fromName: "Alice",
            fromAddress: "alice@example.com",
            subject: "Private",
            snippet: "Secret body",
            sentAt: Date(),
            isUnread: true
        )
        await cache.saveEmails([sample], for: .needsYou)
        #expect(await cache.loadEmails(for: .needsYou)?.count == 1)

        let source = MockCredentialsSource()
        source.hasStoredCredentials = true
        let suiteName = "com.cookie.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let session = Session(source: source, defaults: defaults) {
            await cache.clearAll()
        }

        #expect(session.state == .signedIn(UserProfile(name: "Allister", email: "allister@cookie.example")))
        await session.signOut()

        #expect(session.state == .signedOut(notice: nil))
        #expect(source.clearCount == 1)
        #expect(await cache.loadEmails(for: .needsYou) == nil)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test("Multipart filenames drop quotes, CR, LF, and other header-breaking characters")
    func sanitizesMultipartFilenames() async throws {
        #expect(APIClient.sanitizedMultipartFilename("report.pdf") == "report.pdf")
        #expect(
            APIClient.sanitizedMultipartFilename("evil\"\r\nX-Injected: yes;.pdf")
                == "evilX-Injected: yes.pdf"
        )
        #expect(APIClient.sanitizedMultipartFilename("\r\n\"") == "file")

        let tokens = TokenProvider(current: { "tok" }, renewed: { "tok" }, invalidate: {})
        let captured = CapturedUploadBody()
        let client = APIClient(tokens: tokens) { request in
            await captured.store(request.httpBody ?? Data())
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(#"{"file":{"id":"uploaded","name":"safe.pdf"}}"#.utf8), response)
        }

        let _: FileUploadResponse = try await client.uploadMultipart(
            CookieAPIEndpoints.files,
            fileData: Data("bytes".utf8),
            filename: "notes\"\r\n.pdf",
            mimeType: "application/pdf"
        )
        let body = String(decoding: await captured.body, as: UTF8.self)
        #expect(body.contains("filename=\"notes.pdf\""))
        #expect(body.contains("filename=\"notes\"") == false)
        #expect(body.contains("\r\n.pdf") == false)
    }
}

private actor CapturedUploadBody {
    var body = Data()
    func store(_ data: Data) { body = data }
}
