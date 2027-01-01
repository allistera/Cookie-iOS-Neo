import Foundation
import Observation

@MainActor
@Observable
public final class ReplyComposerStore {
    public enum Mode: Equatable {
        case reply(EmailSummary)
        case compose
    }

    public enum LoadState: Equatable {
        case ready
        case loadingDraft
        case generatingAI
        case failed(String)
    }

    public enum SendState: Equatable {
        case idle
        case sending
        case sent
        case failed(String)
    }

    public let mode: Mode
    public var to: String
    public private(set) var cc = ""
    public private(set) var bcc = ""
    public private(set) var attachments: [DraftAttachment] = []
    public private(set) var followUpAt: String?
    public private(set) var isReadOnly = false
    public private(set) var isDiscarding = false
    public var subject: String
    public var bodyText: String = ""
    public private(set) var isAIGenerated: Bool
    public private(set) var draftID: String?
    public private(set) var updatedAt: String?
    public private(set) var loadState: LoadState = .ready
    public private(set) var sendState: SendState = .idle
    public private(set) var isSavingDraft = false
    public var errorMessage: String?

    private let isCurrentSession: @MainActor () -> Bool
    private let client: any MailNetworking
    private let onDraftSaved: @MainActor (DraftSummary) -> Void
    private let onDraftDeleted: @MainActor (String?) -> Void
    private let onSent: @MainActor (String?) -> Void
    private var autosaveTask: Task<Void, Never>?
    private var pendingSendFingerprint: SendFingerprint?
    private var pendingRequestID: String?
    private var lastSavedSnapshot: SendFingerprint?

    private struct SendFingerprint: Equatable {
        let to: String
        let subject: String
        let text: String
    }

    private var currentSnapshot: SendFingerprint {
        SendFingerprint(
            to: to.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
            text: bodyText
        )
    }

    public init(
        mode: Mode,
        existingDraft: DraftSummary? = nil,
        client: any MailNetworking,
        isCurrentSession: @escaping @MainActor () -> Bool = { true },
        onDraftSaved: @escaping @MainActor (DraftSummary) -> Void = { _ in },
        onDraftDeleted: @escaping @MainActor (String?) -> Void = { _ in },
        onSent: @escaping @MainActor (String?) -> Void = { _ in }
    ) {
        self.mode = mode
        self.client = client
        self.isCurrentSession = isCurrentSession
        self.onDraftSaved = onDraftSaved
        self.onDraftDeleted = onDraftDeleted
        self.onSent = onSent

        switch mode {
        case .reply(let email):
            self.to = existingDraft?.to ?? email.fromAddress
            self.subject = existingDraft?.subject ?? Self.replySubject(for: email.displaySubject)
        case .compose:
            self.to = existingDraft?.to ?? ""
            self.subject = existingDraft?.subject ?? ""
        }
        self.draftID = existingDraft?.id
        self.isAIGenerated = existingDraft?.isAiGenerated ?? false
        if existingDraft != nil { self.loadState = .loadingDraft }
        self.lastSavedSnapshot = currentSnapshot
    }

    static func replySubject(for subject: String) -> String {
        subject.lowercased().hasPrefix("re:") ? subject : "Re: \(subject)"
    }

    public var navigationTitle: String {
        switch mode {
        case .reply: "Reply"
        case .compose: "New email"
        }
    }

    public var replyToMessageID: String? {
        if case .reply(let email) = mode { return email.id }
        return nil
    }

    public var isReply: Bool {
        if case .reply = mode { return true }
        return false
    }

    public var canEdit: Bool {
        isCurrentSession() && !isReadOnly && !isDiscarding && loadState == .ready && sendState != .sending
            && sendState != .sent
    }

    public var canSend: Bool {
        let trimmedTo = to.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTo.isEmpty, !trimmedBody.isEmpty else { return false }
        return canEdit && !isSavingDraft && !currentSnapshot.subject.isEmpty
    }

    public var hasUnsavedContent: Bool {
        currentSnapshot != lastSavedSnapshot
    }

    public func loadExistingDraftIfNeeded() async {
        guard isCurrentSession(), let draftID else { return }
        switch loadState {
        case .loadingDraft, .failed: break
        default: return
        }
        loadState = .loadingDraft
        errorMessage = nil
        do {
            let response: DraftDetailResponse = try await client.get(
                CookieAPIEndpoints.draft(id: draftID),
                decoder: .cookieCamelCase()
            )
            let draft = response.draft
            to = draft.to
            subject = draft.subject
            cc = draft.cc
            bcc = draft.bcc
            attachments = draft.attachments
            followUpAt = draft.followUpAt
            isReadOnly = draft.html?.isEmpty == false
            bodyText = draft.text
            updatedAt = draft.updatedAt
            isAIGenerated = draft.isAiGenerated
            lastSavedSnapshot = currentSnapshot
            loadState = .ready
        } catch is CancellationError {
            return
        } catch let error as APIError {
            loadState = .failed(error.userMessage)
            errorMessage = error.userMessage
        } catch {
            let msg = "Couldn’t load your saved draft. Try again."
            loadState = .failed(msg)
            errorMessage = msg
        }
    }

    /// Generates an editable draft via Cookie AI (`POST /compose`).
    /// Never sends email automatically.
    public func generateAIDraft(
        instruction: String = "Write a concise, helpful reply to this email."
    ) async {
        guard canEdit, !isSavingDraft else { return }
        autosaveTask?.cancel()
        loadState = .generatingAI
        errorMessage = nil

        do {
            let request = AIComposeRequest(
                instruction: instruction,
                to: to.trimmingCharacters(in: .whitespacesAndNewlines),
                subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
                existingText: bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : bodyText,
                replyToMessageId: replyToMessageID
            )
            let response: AIComposeResponse = try await client.post(
                CookieAPIEndpoints.aiCompose,
                body: request,
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            if subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                !response.draft.subject.isEmpty
            {
                subject = response.draft.subject
            }
            bodyText = response.draft.text
            isAIGenerated = true
            loadState = .ready
            scheduleAutosave(debounceNanoseconds: 0)
        } catch is CancellationError {
            loadState = .ready
        } catch let error as APIError {
            loadState = .ready
            errorMessage = error.userMessage
        } catch {
            loadState = .ready
            errorMessage = "Couldn’t draft a reply right now. You can write one directly."
        }
    }

    public func scheduleAutosave(debounceNanoseconds: UInt64 = 1_000_000_000) {
        autosaveTask?.cancel()
        guard hasUnsavedContent, canEdit, !isSavingDraft else { return }
        autosaveTask = Task { @MainActor [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            // A debounce task must never cancel a write already on the wire.
            self.autosaveTask = nil
            await self.saveDraftNow()
        }
    }

    @discardableResult
    public func saveDraftNow() async -> Bool {
        autosaveTask?.cancel()
        autosaveTask = nil
        guard canEdit, !isSavingDraft else { return false }
        guard hasUnsavedContent else { return true }
        let snapshot = currentSnapshot
        isSavingDraft = true
        errorMessage = nil
        defer {
            isSavingDraft = false
            if currentSnapshot != snapshot { scheduleAutosave() }
        }

        var payload = DraftSaveRequest(
            to: snapshot.to, subject: snapshot.subject, text: snapshot.text,
            replyToMessageId: replyToMessageID, expectedUpdatedAt: updatedAt
        )
        payload.cc = cc
        payload.bcc = bcc
        payload.attachmentIds = attachments.map(\.id)
        payload.followUpAt = followUpAt
        do {
            let saved = try await writeDraft(payload)
            guard isCurrentSession() else { return false }
            draftID = saved.id
            updatedAt = saved.updatedAt
            lastSavedSnapshot = snapshot
            onDraftSaved(
                DraftSummary(
                    id: saved.id, to: snapshot.to, subject: snapshot.subject,
                    preview: String(snapshot.text.prefix(140)),
                    replyToMessageId: replyToMessageID, updatedAt: saved.updatedAt,
                    isAiGenerated: isAIGenerated
                )
            )
            return !hasUnsavedContent
        } catch {
            errorMessage = "Couldn’t save your draft. Your edits are still here. Try again."
            return false
        }
    }

    private func writeDraft(_ payload: DraftSaveRequest) async throws -> DraftDetail {
        var request = payload
        if let id = draftID {
            do {
                let response: DraftDetailResponse = try await client.patch(
                    CookieAPIEndpoints.draft(id: id), body: payload,
                    encoder: .cookieCamelCase(), decoder: .cookieCamelCase()
                )
                return response.draft
            } catch APIError.server(status: 409) {
                // Preserve the newer remote copy. Never update or delete it on subsequent retries.
                guard isCurrentSession() else { throw CancellationError() }
                draftID = nil
                updatedAt = nil
                request.expectedUpdatedAt = nil
            }
        }
        let response: DraftDetailResponse = try await client.post(
            CookieAPIEndpoints.drafts, body: request,
            encoder: .cookieCamelCase(), decoder: .cookieCamelCase()
        )
        return response.draft
    }

    @discardableResult
    public func discardDraft() async -> Bool {
        guard canEdit, !isSavingDraft else { return false }
        autosaveTask?.cancel()
        guard let id = draftID else { return true }
        isDiscarding = true
        defer { isDiscarding = false }
        do {
            let _: EmptyResponse = try await client.delete(
                CookieAPIEndpoints.draft(id: id), decoder: .cookieCamelCase()
            )
        } catch APIError.server(status: 404) {
            // Already removed by another device.
        } catch {
            errorMessage = "Couldn’t discard this draft. Try again."
            return false
        }
        draftID = nil
        guard isCurrentSession() else { return false }
        onDraftDeleted(replyToMessageID)
        return true
    }

    /// Sends the email strictly when called from the user's explicit Send tap.
    /// Uses a stable `requestId` per payload so retrying after a transient failure
    /// never double-sends the same message.
    public func send() async -> Bool {
        guard canSend else { return false }
        autosaveTask?.cancel()

        let trimmedTo = to.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)

        let fingerprint = SendFingerprint(to: trimmedTo, subject: trimmedSubject, text: trimmedText)
        let requestID: String
        if fingerprint == pendingSendFingerprint, let existingID = pendingRequestID {
            requestID = existingID
        } else {
            let freshID = UUID().uuidString
            pendingSendFingerprint = fingerprint
            pendingRequestID = freshID
            requestID = freshID
        }

        sendState = .sending
        errorMessage = nil

        var request = SendEmailRequest(
            to: trimmedTo,
            subject: trimmedSubject,
            text: trimmedText,
            replyToMessageId: replyToMessageID,
            requestId: requestID
        )

        request.cc = cc
        request.bcc = bcc
        request.attachmentIds = attachments.map(\.id)
        request.followUpAt = followUpAt
        do {
            let _: SendEmailResponse = try await client.post(
                CookieAPIEndpoints.send,
                body: request,
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            guard isCurrentSession() else { return false }
            sendState = .sent
            pendingSendFingerprint = nil
            pendingRequestID = nil

            if let id = draftID {
                draftID = nil
                let _: EmptyResponse? = try? await client.delete(
                    CookieAPIEndpoints.draft(id: id),
                    decoder: .cookieCamelCase()
                )
            }

            guard isCurrentSession() else { return false }
            onSent(replyToMessageID)
            return true
        } catch is CancellationError {
            sendState = .idle
            return false
        } catch let error as APIError {
            sendState = .failed(error.userMessage)
            errorMessage = error.userMessage
            return false
        } catch {
            let msg = "Couldn’t send your email. Try again."
            sendState = .failed(msg)
            errorMessage = msg
            return false
        }
    }
}
