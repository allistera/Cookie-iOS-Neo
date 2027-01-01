import Foundation
import Testing

#if COOKIE_APP_TESTS
    @testable import Cookie
#else
    @testable import CookieCore
#endif

/// Gate a response after the request reaches transport. Cancellation deliberately
/// does not release it, so stores have to reject late results themselves.
actor ResponseGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    func hold() async {
        guard !released else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func waitForRequest() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while continuation == nil {
            guard ContinuousClock.now < deadline else {
                release()
                throw APIError.transport
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private actor WorkerFixture {
    struct Reply: Sendable {
        let json: String
        let status: Int
        let gate: ResponseGate?
    }

    struct Call: Sendable {
        let body: Data
        let url: URL

        func json() throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
    }

    private var responses: [String: [Reply]] = [:]
    private var calls: [String: [Call]] = [:]

    func enqueue(_ route: String, _ json: String = "{}", status: Int = 200, gate: ResponseGate? = nil) {
        responses[route, default: []].append(Reply(json: json, status: status, gate: gate))
    }

    func requests(_ route: String) -> [Call] { calls[route] ?? [] }

    nonisolated var client: APIClient {
        let provider = TokenProvider(current: { "" }, renewed: { "" }, invalidate: {})
        return APIClient(tokens: provider) { request in
            try await self.respond(to: request)
        }
    }

    private func respond(to request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let route = "\(request.httpMethod ?? "") \(url.path)"
        calls[route, default: []].append(Call(body: request.httpBody ?? Data(), url: url))
        guard responses[route]?.isEmpty == false else { throw APIError.server(status: 404) }
        let reply = responses[route]!.removeFirst()
        await reply.gate?.hold()
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil)
        return (Data(reply.json.utf8), try #require(response))
    }
}

@MainActor
@Suite("Worker contracts and out-of-order responses")
struct ReviewRegressionTests {
    private let server = WorkerFixture()
    private let instant = Date(timeIntervalSince1970: 1_798_826_400)
    private let draft = DraftSummary(id: "d", to: "old@example.org", subject: "Reply")
    private let saved = #"{"draft":{"id":"d","updatedAt":"2027-01-01T12:00:00Z"}}"#
    private let firstPage = #"""
        {"emails":[{"id":"a","sent_at":"2027-01-01T10:00:00Z"},
                   {"id":"b","sent_at":"2027-01-01T11:00:00Z"}]}
        """#

    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = .gmt
        return value
    }

    private func message(_ id: String = "a") -> EmailSummary {
        EmailSummary(
            id: id, fromName: "Original", fromAddress: "old@example.org", subject: "Subject",
            snippet: nil, sentAt: instant, isUnread: false)
    }

    private func cache() -> OfflineMailCache {
        OfflineMailCache(directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    @Test func draftLoadRetryRecipientsAndSendDuringCleanup() async throws {
        let gate = ResponseGate()
        await server.enqueue("GET /drafts/d", status: 500)
        await server.enqueue(
            "GET /drafts/d",
            #"""
            {"draft":{"id":"d","to":"new@example.org","cc":"copy@example.org","bcc":"blind@example.org",
                      "text":"one","subject":"Hello","followUpAt":"2027-01-05T12:00:00Z",
                      "attachments":[{"id":"file","filename":"work.pdf"}]}}
            """#)
        await server.enqueue("PATCH /drafts/d", saved)
        await server.enqueue("POST /send", status: 500)
        await server.enqueue("POST /send", #"{"id":"out"}"#)
        await server.enqueue("DELETE /drafts/d", gate: gate)
        let composer = ReplyComposerStore(mode: .reply(message()), existingDraft: draft, client: server.client)
        await composer.loadExistingDraftIfNeeded()
        #expect(composer.errorMessage != nil)
        await composer.loadExistingDraftIfNeeded()
        #expect(composer.errorMessage == nil)
        #expect(composer.to == "new@example.org")
        composer.bodyText = "two"
        #expect(await composer.saveDraftNow())
        #expect(await composer.send() == false)
        let sending = Task { await composer.send() }
        try await gate.waitForRequest()
        #expect(composer.sendState == .sent)
        #expect(!composer.canSend)
        #expect(!composer.canEdit)
        #expect(await composer.send() == false)
        await gate.release()
        #expect(await sending.value)
        let sends = await server.requests("POST /send")
        let updates = await server.requests("PATCH /drafts/d")
        #expect(updates.count == 1)
        try #require(sends.count == 2)
        let firstID = try #require(sends[0].json()["requestId"] as? String)
        #expect(try sends[1].json()["requestId"] as? String == firstID)
        for request in sends + updates {
            let json = try request.json()
            #expect(json["to"] as? String == "new@example.org")
            #expect(json["cc"] as? String == "copy@example.org")
            #expect(json["bcc"] as? String == "blind@example.org")
            #expect(json["attachmentIds"] as? [String] == ["file"])
            #expect(json["followUpAt"] as? String == "2027-01-05T12:00:00Z")
        }
    }

    @Test func delayedDraftCannotWriteAfterSessionReset() async {
        let cache = cache()
        let mail = MailStore(client: server.client, cache: cache)
        let session = mail.sessionID
        let composer = ReplyComposerStore(
            mode: .reply(message()), client: server.client, isCurrentSession: { mail.sessionID == session }
        )
        #expect(!composer.hasUnsavedContent)
        composer.to = "changed@example.org"
        #expect(composer.hasUnsavedContent)
        mail.resetForSignOut()
        #expect(await composer.saveDraftNow() == false)
        #expect(await server.requests("POST /drafts").isEmpty)
        await cache.clearAll()
    }

    @Test func richDraftCannotBeReplacedByPlainText() async {
        await server.enqueue("GET /drafts/d", #"{"draft":{"id":"d","text":"one","html":"<b>one</b>"}}"#)
        let composer = ReplyComposerStore(mode: .compose, existingDraft: draft, client: server.client)
        await composer.loadExistingDraftIfNeeded()
        #expect(composer.isReadOnly)
        #expect(!composer.canEdit)
        #expect(await composer.saveDraftNow() == false)
        #expect(await composer.send() == false)
        #expect(await server.requests("PATCH /drafts/d").isEmpty)
        #expect(await server.requests("POST /send").isEmpty)
    }

    @Test func autosaveKeepsLaterEditsAndPreservesConflictingVersion() async throws {
        let gate = ResponseGate()
        await server.enqueue("POST /drafts", saved, gate: gate)
        await server.enqueue("PATCH /drafts/d", status: 500)
        await server.enqueue("PATCH /drafts/d", status: 409)
        await server.enqueue("POST /drafts", #"{"draft":{"id":"copy"}}"#)
        let composer = ReplyComposerStore(mode: .compose, client: server.client)
        composer.bodyText = "first"
        composer.scheduleAutosave(debounceNanoseconds: 0)
        try await gate.waitForRequest()
        composer.bodyText = "second"
        composer.scheduleAutosave()
        await gate.release()
        let deadline = ContinuousClock.now + .seconds(3)
        while composer.isSavingDraft && ContinuousClock.now < deadline { await Task.yield() }
        #expect(composer.hasUnsavedContent)
        #expect(await composer.saveDraftNow() == false)
        #expect(composer.errorMessage != nil)
        #expect(composer.hasUnsavedContent)
        #expect(await composer.saveDraftNow())
        #expect(composer.draftID == "copy")
        let posts = await server.requests("POST /drafts")
        try #require(posts.count == 2)
        #expect(try posts[0].json()["text"] as? String == "first")
        #expect(try posts[1].json()["text"] as? String == "second")
        #expect(try posts[1].json()["expectedUpdatedAt"] == nil)
    }

    @Test func automationRefreshDuringToggleAndCancelledFirstLoad() async throws {
        let initial = #"{"automations":[{"id":"a","enabled":false},{"id":"b","enabled":false}]}"#
        let reordered = #"{"automations":[{"id":"b","enabled":false},{"id":"a","enabled":false}]}"#
        let cancelled = ResponseGate()
        let toggle = ResponseGate()
        await server.enqueue("GET /automations", initial, gate: cancelled)
        await server.enqueue("GET /automations", initial)
        await server.enqueue("GET /automations", reordered)
        await server.enqueue("PATCH /automations", #"{"automation":{"id":"a","enabled":true}}"#, gate: toggle)
        let store = AutomationsStore(client: server.client)
        let first = Task { await store.loadIfNeeded() }
        try await cancelled.waitForRequest()
        first.cancel()
        await cancelled.release()
        await first.value
        #expect(store.phase == .idle)
        await store.loadIfNeeded()
        let item = try #require(store.automations.first)
        let change = Task { await store.setEnabled(item, enabled: true) }
        try await toggle.waitForRequest()
        #expect(await store.setEnabled(item, enabled: false) == false)
        await store.refresh()
        await toggle.release()
        #expect(await change.value)
        #expect(store.automations.map(\.id) == ["b", "a"])
        #expect(store.automations.map(\.enabled) == [false, true])

        await server.enqueue("POST /automations", #"{"automation":{"id":"c","enabled":true}}"#)
        let prompt = "When a parcel arrives, notify me"
        store.draftPrompt = prompt
        #expect(await store.createFromNaturalLanguage())
        let posts = await server.requests("POST /automations")
        let json = try #require(posts.first).json()
        #expect(json["instruction"] as? String == prompt)
        let trigger = try #require(json["trigger"] as? [String: String])
        #expect(trigger == ["event": "email_received", "type": "event", "timeZone": TimeZone.current.identifier])
    }

    @Test func linkRetryUsesCreatedDocumentAndPersistsParagraph() async throws {
        let response = #"{"document":{"id":"document","title":"Link","updated_at":"2027-01-01T12:00:00Z"}}"#
        await server.enqueue("POST /documents", response)
        await server.enqueue("PATCH /documents", status: 500)
        await server.enqueue("PATCH /documents", response)
        let store = DocumentsStore(client: server.client)
        let url = "https://example.org/docs"
        #expect(await store.saveLink(rawURL: url) == false)
        #expect(await store.saveLink(rawURL: url))
        let creates = await server.requests("POST /documents")
        let updates = await server.requests("PATCH /documents")
        #expect(creates.count == 1)
        #expect(try creates.first?.json()["kind"] as? String == "document")
        #expect(updates.count == 2)
        let json = try #require(updates.last).json()
        #expect(json["id"] as? String == "document")
        #expect(json["updatedAt"] as? String == "2027-01-01T12:00:00.000Z")
        let block = try #require((json["blocks"] as? [[String: Any]])?.first)
        #expect(block["type"] as? String == "paragraph")
        #expect((block["data"] as? [String: String])?["text"] == url)
        #expect(store.documents.map(\.id) == ["document"])
    }

    @Test func recurringTasksNestedProjectsAndCalendarCoverage() async throws {
        let friday = instant
        await server.enqueue(
            "GET /projects",
            #"""
            {"projects":[{"id":"p","position":0.001},{"id":"c","parentId":"p"},{"id":"g","parentId":"c"}]}
            """#)
        await server.enqueue(
            "GET /task-items",
            #"""
            {"items":[{"id":"a","projectId":"p","position":1.001,"recurrence":"daily","dueDate":"2027-01-01"},
                      {"id":"b","projectId":"c"},{"id":"c","projectId":"g"}]}
            """#)
        await server.enqueue(
            "GET /calendar-events",
            #"""
            {"events":[{"id":"day","date":"2027-01-04","start":"09:00","duration":490},
                       {"id":"evening","date":"2027-01-04","start":"19:00","duration":45}]}
            """#)
        await server.enqueue("PATCH /task-items", #"{"item":{"id":"a","projectId":"p","dueDate":"2027-01-02"}}"#)
        await server.enqueue("PATCH /task-items", #"{"item":{"id":"b","projectId":"c"}}"#)
        let store = PlanStore(client: server.client, now: { friday }, calendar: utc)
        await store.refresh()
        #expect(store.phase == .loaded)
        let ids = store.projectSections.flatMap(\.projects).flatMap(\.tasks).map(\.id)
        #expect(ids == ["a", "b", "c"])
        let recurring = try #require(store.taskItems.first)
        #expect(recurring.position == 1.001)
        #expect(store.projects.first?.position == 0.001)
        let calendar = await server.requests("GET /calendar-events")
        #expect(calendar.first?.url.query?.contains("to=2027-01-07") == true)
        #expect(store.findNextAvailableSlot(for: recurring)?.dateISO == "2027-01-05")
        #expect(await store.toggleTaskCompletion(recurring))
        #expect(store.taskItems.first?.dueDate == "2027-01-02")
        let normal = try #require(store.taskItems.first { $0.id == "b" })
        #expect(await store.toggleTaskCompletion(normal))
        let patches = await server.requests("PATCH /task-items")
        #expect(try patches.first?.json()["today"] as? String == "2027-01-01")
        #expect(try patches.first?.json()["expectedDueDate"] as? String == "2027-01-01")
        #expect(try patches.last?.json()["today"] == nil)
        #expect(try patches.last?.json()["expectedDueDate"] == nil)
    }

    @Test func liveMailAndNewOccurrenceAfterCompletion() async throws {
        let fixture = #"""
            {"tasks":[{"id":"t","content":"Review","due_date":"2027-01-01"}],
             "live":{"mail":[{"message_id":"m","sent_at":"2027-01-01T10:00:00Z","from_address":"sender@example.org",
                              "preview":"Read this","reason":"important"}]}}
            """#
        await server.enqueue("GET /tasks", fixture)
        await server.enqueue("POST /tasks")
        await server.enqueue("GET /tasks", fixture.replacingOccurrences(of: "2027-01-01", with: "2027-01-02"))
        let store = TodayStore(client: server.client, calendar: utc)
        await store.refresh()
        #expect(store.liveMail.first?.id == "m")
        #expect(store.liveMail.first?.previewText == "Read this")
        let item = try #require(store.attentionItems.first { $0.id == "task:t" })
        #expect(await store.complete(item))
        await store.refresh()
        #expect(store.tasks.first?.dueDate == "2027-01-02")
        #expect(store.attentionItems.contains { $0.id == "task:t" })
        let broken = Data(fixture.replacingOccurrences(of: "message_id", with: "unexpected").utf8)
        #expect(throws: DecodingError.self) {
            try JSONDecoder.cookieAPI().decode(TodayPayload.self, from: broken)
        }
    }

    @Test func refreshingWhileCompletingKeepsTheNextOccurrence() async throws {
        let gate = ResponseGate()
        for day in ["2027-01-01", "2027-01-02"] {
            await server.enqueue("GET /tasks", #"{"tasks":[{"id":"t","due_date":"\#(day)"}]}"#)
        }
        await server.enqueue("POST /tasks", gate: gate)
        let store = TodayStore(client: server.client, calendar: utc)
        await store.refresh()
        let item = try #require(store.attentionItems.first)
        let change = Task { await store.complete(item) }
        try await gate.waitForRequest()
        #expect(store.attentionItems.isEmpty)
        await store.refresh()
        #expect(store.attentionItems.first?.dueDate == "2027-01-02")
        await gate.release()
        #expect(await change.value)
        #expect(store.attentionItems.first?.dueDate == "2027-01-02")
        #expect(await store.complete(item) == false)
        #expect(await server.requests("POST /tasks").count == 1)
    }

    @Test func inFlightRefreshDoesNotRestoreArchivedOrSnoozedMail() async throws {
        let archiveRefresh = ResponseGate()
        let snoozeRefresh = ResponseGate()
        await server.enqueue("GET /emails", firstPage)
        await server.enqueue("GET /emails", firstPage, gate: archiveRefresh)
        await server.enqueue("PATCH /messages")
        await server.enqueue("GET /emails", firstPage)
        await server.enqueue("GET /emails", firstPage, gate: snoozeRefresh)
        await server.enqueue("PATCH /messages")
        let cache = cache()
        let store = MailStore(client: server.client, cache: cache)
        await store.refresh()
        let archived = try #require(store.currentEmails.first)
        let refreshAfterArchive = Task { await store.refresh() }
        try await archiveRefresh.waitForRequest()
        #expect(await store.archive(archived, undoTimeoutNanoseconds: 0))
        #expect(store.currentEmails.map(\.id) == ["b"])
        await archiveRefresh.release()
        await refreshAfterArchive.value
        #expect(store.currentEmails.map(\.id) == ["b"])

        await store.refresh()
        #expect(store.currentEmails.map(\.id) == ["a", "b"])
        let snoozed = try #require(store.currentEmails.first)
        let refreshAfterSnooze = Task { await store.refresh() }
        try await snoozeRefresh.waitForRequest()
        #expect(await store.snooze(snoozed, until: instant.addingTimeInterval(3600)))
        #expect(store.currentEmails.map(\.id) == ["b"])
        await snoozeRefresh.release()
        await refreshAfterSnooze.value
        #expect(store.currentEmails.map(\.id) == ["b"])
        await cache.clearAll()
    }

    @Test func lateArchiveDoesNotRestoreOtherRowsOrPreviousSession() async throws {
        let first = ResponseGate()
        let last = ResponseGate()
        await server.enqueue("GET /emails", firstPage)
        await server.enqueue("PATCH /messages", status: 500, gate: first)
        await server.enqueue("PATCH /messages")
        await server.enqueue("PATCH /messages", status: 500, gate: last)
        let cache = cache()
        let store = MailStore(client: server.client, cache: cache)
        await store.refresh()
        let a = try #require(store.currentEmails.first)
        let b = try #require(store.currentEmails.last)
        let archive = Task { await store.archive(a) }
        try await first.waitForRequest()
        #expect(await store.archive(b))
        await first.release()
        #expect(await archive.value == false)
        #expect(store.currentEmails.map(\.id) == ["a"])
        let stale = Task { await store.archive(a) }
        try await last.waitForRequest()
        store.resetForSignOut()
        await cache.clearAll()
        await last.release()
        #expect(await stale.value == false)
        #expect(store.currentEmails.isEmpty)
        #expect(store.actionError == nil)
        #expect(store.pendingUndoArchive == nil)
    }

    @Test func pauseAndInactiveSegmentRefresh() async throws {
        let cache = cache()
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cutoff = try #require(ISO8601Date.parse("2027-01-01T10:30:00Z"))
        let today = TodayStore(client: server.client, defaults: defaults, now: { cutoff })
        let store = MailStore(client: server.client, cache: cache, pauseDate: { today.pausedAt })
        await today.togglePause()
        for _ in 0..<4 { await server.enqueue("GET /emails", firstPage) }
        await store.loadIfNeeded()
        #expect(store.currentEmails.map(\.id) == ["a"])
        await store.handleRealtimeUpdate()
        #expect(await server.requests("GET /emails").count == 1)
        await today.togglePause()
        await store.loadIfNeeded()
        #expect(store.currentEmails.map(\.id) == ["a", "b"])
        store.selectedSegment = .feed
        await store.handleRealtimeUpdate()
        store.selectedSegment = .needsYou
        await store.loadIfNeeded()
        #expect(await server.requests("GET /emails").count == 4)
        await cache.clearAll()
    }

    @Test func searchSubmissionAndClearCancelOlderResults() async throws {
        let cache = cache()
        let store = SearchStore(client: server.client, cache: cache)
        for replacement in ["new", ""] {
            let gate = ResponseGate()
            await server.enqueue("GET /search", #"{"query":"old","results":[]}"#, gate: gate)
            store.query = "old"
            let earlier = Task { await store.searchImmediately() }
            try await gate.waitForRequest()
            store.query = replacement
            if replacement.isEmpty {
                store.scheduleSearch()
            } else {
                await server.enqueue(
                    "GET /search",
                    #"""
                    {"query":"new","results":[{"id":"new","sent_at":"2027-01-01T12:00:00Z"}]}
                    """#)
                await store.searchImmediately()
            }
            await gate.release()
            await earlier.value
            #expect(store.results.map(\.id) == (replacement.isEmpty ? [] : ["new"]))
            #expect(store.phase == (replacement.isEmpty ? .idle : .loaded(isOfflineResults: false)))
        }
        await cache.clearAll()
    }

    @Test func coldMessageUsesSelectedThreadEnvelopeAndPreparesHTML() async throws {
        let cache = cache()
        await server.enqueue(
            "GET /messages",
            #"""
            {"id":"m","body_html":"<img width='1' height='1' src='https://example.org/pixel'><p>body</p>",
             "thread":[{"id":"x","from_address":"other@example.org","sent_at":"2027-01-01T09:00:00Z"},
                       {"id":"m","from_address":"sender@example.org","sent_at":"2027-01-01T10:00:00Z"}]}
            """#)
        let email = EmailSummary(
            id: "m", fromName: nil, fromAddress: "", subject: nil, snippet: nil,
            sentAt: .distantPast, isUnread: false)
        let detail = MessageDetailStore(email: email, client: server.client, cache: cache)
        await detail.load()
        #expect(detail.email.fromAddress == "sender@example.org")
        #expect(detail.email.sentAt == ISO8601Date.parse("2027-01-01T10:00:00Z"))
        #expect(detail.preparedHTML?.contains("pixel") == false)
        #expect(!detail.hasBlockedRemoteImages)
        await cache.clearAll()
    }

    @Test func catchUpRequiresDecisionEvidenceWithinLeave() async throws {
        await server.enqueue(
            "GET /calendar-events", #"{"events":[{"id":"l","title":"Annual leave","date":"2026-12-30"}]}"#)
        await server.enqueue(
            "GET /timeline",
            #"""
            {"items":[{"id":"x","kind":"mail_received","at":"2026-12-26T09:00:00Z","title":"Approved budget"},
                      {"id":"y","kind":"mail_received","at":"2026-12-30T18:00:00Z","title":"Weekly newsletter"}]}
            """#)
        let current = instant
        let suite = "com.cookie.tests.catchup.leave.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CatchUpStore(client: server.client, defaults: defaults, now: { current }, calendar: utc)
        await store.load()
        guard case .loaded(let report) = store.phase else {
            Issue.record("Catch up failed to load")
            return
        }
        #expect(report.rangeSubtitle.contains("30 December"))
        #expect(report.decisionsMade.isEmpty)
    }

    @Test func paginationDropsOldPagesAfterARefresh() async throws {
        let gate = ResponseGate()
        await server.enqueue(
            "GET /emails",
            #"""
            {"emails":[{"id":"a","sent_at":"2027-01-01T10:00:00Z"}],"next_cursor":"next"}
            """#)
        await server.enqueue("GET /emails", firstPage, gate: gate)
        await server.enqueue("GET /emails", #"{"emails":[{"id":"fresh","sent_at":"2027-01-01T12:00:00Z"}]}"#)
        let cache = cache()
        let store = MailStore(client: server.client, cache: cache)
        await store.refresh()
        let pagination = Task { await store.loadNextPage(in: .needsYou) }
        try await gate.waitForRequest()
        await store.refresh()
        await gate.release()
        await pagination.value
        #expect(store.currentEmails.map(\.id) == ["fresh"])
        await store.loadNextPage(in: .needsYou)
        #expect(await server.requests("GET /emails").count == 3)
        await cache.clearAll()
    }

    @Test func resettingDuringPlanUpdateDiscardsLateFailure() async throws {
        let gate = ResponseGate()
        await server.enqueue("GET /projects", #"{"projects":[]}"#)
        await server.enqueue("GET /task-items", #"{"items":[{"id":"a","content":"Review"}]}"#)
        await server.enqueue("GET /calendar-events", #"{"events":[],"truncated":true}"#)
        await server.enqueue("PATCH /task-items", status: 500, gate: gate)
        let store = PlanStore(client: server.client)
        await store.refresh()
        let task = try #require(store.taskItems.first)
        #expect(store.findNextAvailableSlot(for: task) == nil)
        let change = Task { await store.toggleTaskCompletion(task) }
        try await gate.waitForRequest()
        store.resetForSignOut()
        await gate.release()
        #expect(await change.value == false)
        #expect(store.taskItems.isEmpty)
        #expect(store.actionError == nil)
    }

    @Test func uploadReplaysSameMultipartBodyOnRenewal() async throws {
        await server.enqueue("POST /files", status: 401)
        await server.enqueue("POST /files", #"{"file":{"id":"uploaded","name":"sample.pdf"}}"#)
        let store = DocumentsStore(client: server.client)
        store.selectedFolderID = "work"
        let uploaded = await store.uploadFile(
            data: Data("sample bytes".utf8), filename: "sample.pdf", mimeType: "application/pdf"
        )
        #expect(uploaded)
        let posts = await server.requests("POST /files")
        try #require(posts.count == 2)
        #expect(posts[0].body == posts[1].body)
        let body = String(decoding: posts[0].body, as: UTF8.self)
        #expect(body.contains("name=\"folder\"\r\n\r\nwork\r\n"))
        #expect(body.contains("filename=\"sample.pdf\""))
        #expect(body.contains("\r\n\r\nsample bytes\r\n"))
    }

    @Test func importerRejectsOversizedFilesBeforeUpload() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("hello".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try await DocumentImport.read(url) == Data("hello".utf8))
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: UInt64(DocumentImport.maxFileBytes + 1))
        try file.close()
        await #expect(throws: DocumentImport.Failure.tooLarge) {
            try await DocumentImport.read(url)
        }
    }
}
