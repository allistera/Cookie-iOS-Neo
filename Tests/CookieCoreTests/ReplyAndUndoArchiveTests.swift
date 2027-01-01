import Foundation
import Testing
#if COOKIE_APP_TESTS
@testable import Cookie
#else
@testable import CookieCore
#endif

private actor StubReplyNetwork: MailNetworking {
    var emails: [EmailSummary] = []
    var drafts: [String: DraftDetail] = [:]
    var sentRequests: [SendEmailRequest] = []
    var deletedPaths: [String] = []
    var patches: [MessagePatchRequest] = []
    var failSendOnce = false

    func configure(emails: [EmailSummary], drafts: [DraftDetail]) {
        self.emails = emails
        self.drafts = Dictionary(uniqueKeysWithValues: drafts.map { ($0.id, $0) })
    }

    func setFailSendOnce(_ value: Bool) {
        failSendOnce = value
    }

    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if endpoint.path == "/emails" {
            let data = try JSONEncoder.cookieAPI().encode(EmailsPageResponse(emails: emails))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/drafts" {
            let summaries = drafts.values.map {
                DraftSummary(
                    id: $0.id,
                    to: $0.to,
                    subject: $0.subject,
                    preview: String($0.text.prefix(140)),
                    replyToMessageId: $0.replyToMessageId,
                    updatedAt: $0.updatedAt,
                    isAiGenerated: $0.isAiGenerated
                )
            }
            let data = try JSONEncoder.cookieCamelCase().encode(DraftListResponse(drafts: summaries))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path.hasPrefix("/drafts/") {
            let id = String(endpoint.path.dropFirst("/drafts/".count))
            guard let detail = drafts[id] else { throw APIError.server(status: 404) }
            let data = try JSONEncoder.cookieCamelCase().encode(DraftDetailResponse(draft: detail))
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
        if endpoint.path == "/send", let request = body as? SendEmailRequest {
            sentRequests.append(request)
            if failSendOnce {
                failSendOnce = false
                throw APIError.transport
            }
            let data = try JSONEncoder.cookieCamelCase().encode(SendEmailResponse(id: "ok", messageId: "m-sent"))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/drafts", let save = body as? DraftSaveRequest {
            let detail = DraftDetail(
                id: "draft-created",
                to: save.to,
                subject: save.subject,
                text: save.text,
                replyToMessageId: save.replyToMessageId,
                updatedAt: "2026-12-29T12:00:00.000Z",
                isAiGenerated: false
            )
            drafts[detail.id] = detail
            let data = try JSONEncoder.cookieCamelCase().encode(DraftDetailResponse(draft: detail))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/compose" {
            let response = AIComposeResponse(
                draft: AIComposeDraft(subject: "Re: Timesheet", text: "Hi Abhishek,\n\nWill do today.\n\nAllister")
            )
            let data = try JSONEncoder.cookieCamelCase().encode(response)
            return try decoder.decode(Response.self, from: data)
        }
        throw APIError.server(status: 404)
    }

    func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if endpoint.path.hasPrefix("/drafts/"), let save = body as? DraftSaveRequest {
            let id = String(endpoint.path.dropFirst("/drafts/".count))
            let detail = DraftDetail(
                id: id,
                to: save.to,
                subject: save.subject,
                text: save.text,
                replyToMessageId: save.replyToMessageId,
                updatedAt: "2026-12-29T12:05:00.000Z",
                isAiGenerated: drafts[id]?.isAiGenerated ?? false
            )
            drafts[id] = detail
            let data = try JSONEncoder.cookieCamelCase().encode(DraftDetailResponse(draft: detail))
            return try decoder.decode(Response.self, from: data)
        }
        if let patch = body as? MessagePatchRequest {
            patches.append(patch)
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
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.decoding
    }

    func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        deletedPaths.append(endpoint.path)
        if endpoint.path.hasPrefix("/drafts/") {
            let id = String(endpoint.path.dropFirst("/drafts/".count))
            drafts.removeValue(forKey: id)
        }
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

@Suite("Replying and Archive with Undo")
struct ReplyAndUndoArchiveTests {
    @Test("Reviewing an AI draft never sends until explicit tap, reuses requestId on retry, and deletes draft after send")
    @MainActor
    func replyDraftReviewRetryAndSend() async {
        let client = StubReplyNetwork()
        let email = EmailSummary(
            id: "msg-timesheet",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "December timesheet approval",
            snippet: "Submit by 31 December.",
            sentAt: Date(),
            isUnread: true
        )
        let draftDetail = DraftDetail(
            id: "draft-1",
            to: "abhishek@company.example",
            subject: "December timesheet approval",
            text: "Hi Abhishek,\n\nI'll submit today.",
            replyToMessageId: "msg-timesheet",
            updatedAt: "2026-12-29T10:00:00.000Z",
            isAiGenerated: true
        )
        let summary = DraftSummary(
            id: "draft-1",
            to: draftDetail.to,
            subject: draftDetail.subject,
            preview: draftDetail.text,
            replyToMessageId: "msg-timesheet",
            updatedAt: draftDetail.updatedAt,
            isAiGenerated: true
        )
        await client.configure(emails: [email], drafts: [draftDetail])

        var sentMessageID: String?
        let composer = ReplyComposerStore(
            mode: .reply(email),
            existingDraft: summary,
            client: client,
            onSent: { sentMessageID = $0 }
        )

        await composer.loadExistingDraftIfNeeded()
        #expect(composer.isAIGenerated == true)
        #expect(composer.bodyText == "Hi Abhishek,\n\nI'll submit today.")
        #expect(composer.hasUnsavedContent == false)
        #expect(await client.sentRequests.isEmpty)

        // Edit and save draft before sending.
        composer.bodyText = "Hi Abhishek,\n\nI'll submit by 31 December."
        #expect(composer.hasUnsavedContent == true)
        await composer.saveDraftNow()
        #expect(composer.hasUnsavedContent == false)
        #expect(await client.sentRequests.isEmpty)

        // First send fails transiently; retry must reuse the exact same requestId.
        await client.setFailSendOnce(true)
        let firstAttempt = await composer.send()
        #expect(firstAttempt == false)

        let retryAttempt = await composer.send()
        #expect(retryAttempt == true)
        #expect(sentMessageID == "msg-timesheet")

        let sent = await client.sentRequests
        #expect(sent.count == 2)
        #expect(sent[0].requestId == sent[1].requestId)
        #expect(sent[1].replyToMessageId == "msg-timesheet")
        #expect(await client.deletedPaths == ["/drafts/draft-1"])
    }

    @Test("Draft with Cookie fills editable body and marks AI notice without sending")
    @MainActor
    func generateAIDraftNeverSends() async {
        let client = StubReplyNetwork()
        let email = EmailSummary(
            id: "msg-1",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "Timesheet",
            snippet: "Please submit.",
            sentAt: Date(),
            isUnread: false
        )
        let composer = ReplyComposerStore(mode: .reply(email), client: client)
        #expect(composer.subject == "Re: Timesheet")

        await composer.generateAIDraft()
        #expect(composer.isAIGenerated == true)
        #expect(composer.bodyText.contains("Will do today."))
        #expect(await client.sentRequests.isEmpty)
    }

    @Test("Archive with undo removes row, presents undo banner, and restores row + server state on Undo")
    @MainActor
    func archiveAndUndoRestoresRow() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CookieUndoTest-\(UUID().uuidString)", isDirectory: true)
        let cache = OfflineMailCache(directoryURL: tempDir)
        let client = StubReplyNetwork()
        let first = EmailSummary(
            id: "msg-1",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "December timesheet approval",
            snippet: "Submit by 31 December.",
            sentAt: Date(),
            isUnread: true
        )
        let second = EmailSummary(
            id: "msg-2",
            fromName: "Namecheap Renewals",
            fromAddress: "renewals@namecheap.example",
            subject: "Domain renewal",
            snippet: "Renew by 20 January.",
            sentAt: Date().addingTimeInterval(-3600),
            isUnread: false
        )
        await client.configure(emails: [first, second], drafts: [])

        let store = MailStore(client: client, cache: cache)
        await store.refresh(segment: .needsYou)
        #expect(store.currentEmails.map(\.id) == ["msg-1", "msg-2"])

        let archived = await store.archive(first, undoTimeoutNanoseconds: 0)
        #expect(archived == true)
        #expect(store.currentEmails.map(\.id) == ["msg-2"])
        #expect(store.pendingUndoArchive?.email.id == "msg-1")

        let undone = await store.undoLastArchive()
        #expect(undone == true)
        #expect(store.currentEmails.map(\.id) == ["msg-1", "msg-2"])
        #expect(store.pendingUndoArchive == nil)

        let patches = await client.patches
        #expect(patches.count == 2)
        #expect(patches[0].isArchived == true)
        #expect(patches[1].isArchived == false)

        await cache.clearAll()
    }

    @Test("Reply prefixes Re: unless the subject already starts with Re:")
    @MainActor
    func replySubjectAddsRePrefixOnce() {
        let client = StubReplyNetwork()
        let plain = EmailSummary(
            id: "msg-plain",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "December timesheet approval",
            snippet: "Submit by 31 December.",
            sentAt: Date(),
            isUnread: true
        )
        let alreadyPrefixed = EmailSummary(
            id: "msg-re",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "Re: December timesheet approval",
            snippet: "Thanks.",
            sentAt: Date(),
            isUnread: false
        )
        let existing = DraftSummary(
            id: "draft-keep",
            to: "abhishek@company.example",
            subject: "Custom draft subject",
            preview: "Hi",
            replyToMessageId: "msg-plain",
            updatedAt: "2026-12-29T10:00:00.000Z",
            isAiGenerated: false
        )

        #expect(ReplyComposerStore(mode: .reply(plain), client: client).subject == "Re: December timesheet approval")
        #expect(
            ReplyComposerStore(mode: .reply(alreadyPrefixed), client: client).subject
                == "Re: December timesheet approval"
        )
        #expect(
            ReplyComposerStore(mode: .reply(plain), existingDraft: existing, client: client).subject
                == "Custom draft subject"
        )
        #expect(ReplyComposerStore(mode: .compose, client: client).subject == "")
    }

    @Test("Undo after archive does not insert into the selected list when original locations are missing")
    @MainActor
    func undoWithoutOriginalLocationsLeavesSelectedListUnchanged() async {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CookieUndoMissingLocations-\(UUID().uuidString)", isDirectory: true)
        let cache = OfflineMailCache(directoryURL: tempDir)
        let client = StubReplyNetwork()
        let listed = EmailSummary(
            id: "msg-1",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "December timesheet approval",
            snippet: "Submit by 31 December.",
            sentAt: Date(),
            isUnread: true
        )
        let outsider = EmailSummary(
            id: "msg-search",
            fromName: "Namecheap Renewals",
            fromAddress: "renewals@namecheap.example",
            subject: "Domain renewal",
            snippet: "Renew by 20 January.",
            sentAt: Date().addingTimeInterval(-3600),
            isUnread: false
        )
        await client.configure(emails: [listed], drafts: [])

        let store = MailStore(client: client, cache: cache)
        await store.refresh(segment: .needsYou)
        #expect(store.currentEmails.map(\.id) == ["msg-1"])

        store.recordArchivedExternally(outsider, undoTimeoutNanoseconds: 0)
        #expect(store.currentEmails.map(\.id) == ["msg-1"])
        #expect(store.pendingUndoArchive?.email.id == "msg-search")
        #expect(store.pendingUndoArchive?.locations.isEmpty == true)

        let undone = await store.undoLastArchive()
        #expect(undone == true)
        #expect(store.currentEmails.map(\.id) == ["msg-1"])
        #expect(store.pendingUndoArchive == nil)

        let patches = await client.patches
        #expect(patches.count == 1)
        #expect(patches[0].id == "msg-search")
        #expect(patches[0].isArchived == false)

        await cache.clearAll()
    }
}
