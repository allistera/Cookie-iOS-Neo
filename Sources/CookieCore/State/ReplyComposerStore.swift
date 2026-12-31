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
    public let recipientDisplayName: String?
    public var subject: String
    public var bodyText: String = ""
    public private(set) var isAIGenerated: Bool
    public private(set) var draftID: String?
    public private(set) var updatedAt: String?
    public private(set) var loadState: LoadState = .ready
    public private(set) var sendState: SendState = .idle
    public private(set) var isSavingDraft = false
    public var errorMessage: String?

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
        onDraftSaved: @escaping @MainActor (DraftSummary) -> Void = { _ in },
        onDraftDeleted: @escaping @MainActor (String?) -> Void = { _ in },
        onSent: @escaping @MainActor (String?) -> Void = { _ in }
    ) {
        self.mode = mode
        self.client = client
        self.onDraftSaved = onDraftSaved
        self.onDraftDeleted = onDraftDeleted
        self.onSent = onSent

        switch mode {
        case .reply(let email):
            self.to = existingDraft?.to.isEmpty == false ? (existingDraft?.to ?? email.fromAddress) : email.fromAddress
            self.recipientDisplayName = email.senderName
            if let existingSubject = existingDraft?.subject, !existingSubject.isEmpty {
                self.subject = existingSubject
            } else {
                self.subject = email.displaySubject
            }
            self.draftID = existingDraft?.id
            self.isAIGenerated = existingDraft?.isAiGenerated ?? false
            if existingDraft != nil {
                self.loadState = .loadingDraft
            }
        case .compose:
            self.to = existingDraft?.to ?? ""
            self.recipientDisplayName = nil
            self.subject = existingDraft?.subject ?? ""
            self.draftID = existingDraft?.id
            self.isAIGenerated = existingDraft?.isAiGenerated ?? false
            if existingDraft != nil {
                self.loadState = .loadingDraft
            }
        }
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

    public var canSend: Bool {
        let trimmedTo = to.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTo.isEmpty, !trimmedBody.isEmpty else { return false }
        return sendState != .sending && loadState != .loadingDraft && loadState != .generatingAI
    }

    public var hasUnsavedContent: Bool {
        if let lastSavedSnapshot, currentSnapshot == lastSavedSnapshot {
            return false
        }
        return !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (!isReply && (!to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    }

    public func loadExistingDraftIfNeeded() async {
        guard let draftID, loadState == .loadingDraft else { return }
        do {
            let response: DraftDetailResponse = try await client.get(
                CookieAPIEndpoints.draft(id: draftID),
                decoder: .cookieCamelCase()
            )
            let draft = response.draft
            if !draft.to.isEmpty { to = draft.to }
            if !draft.subject.isEmpty { subject = draft.subject }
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
        guard sendState != .sending, loadState != .generatingAI else { return }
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
        guard hasUnsavedContent, sendState != .sending, sendState != .sent else { return }
        autosaveTask = Task { @MainActor [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            await self.saveDraftNow()
        }
    }

    public func saveDraftNow() async {
        autosaveTask?.cancel()
        guard hasUnsavedContent, sendState != .sending, sendState != .sent else { return }
        isSavingDraft = true
        defer { isSavingDraft = false }

        let payload = DraftSaveRequest(
            to: to.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
            text: bodyText,
            replyToMessageId: replyToMessageID,
            expectedUpdatedAt: updatedAt
        )

        do {
            let response: DraftDetailResponse
            if let draftID {
                response = try await client.patch(
                    CookieAPIEndpoints.draft(id: draftID),
                    body: payload,
                    encoder: .cookieCamelCase(),
                    decoder: .cookieCamelCase()
                )
            } else {
                response = try await client.post(
                    CookieAPIEndpoints.drafts,
                    body: payload,
                    encoder: .cookieCamelCase(),
                    decoder: .cookieCamelCase()
                )
            }
            let saved = response.draft
            draftID = saved.id
            updatedAt = saved.updatedAt
            lastSavedSnapshot = currentSnapshot
            onDraftSaved(
                DraftSummary(
                    id: saved.id,
                    to: saved.to,
                    subject: saved.subject,
                    preview: String(saved.text.prefix(140)),
                    replyToMessageId: saved.replyToMessageId ?? replyToMessageID,
                    updatedAt: saved.updatedAt,
                    isAiGenerated: isAIGenerated
                )
            )
        } catch {
            return
        }
    }

    public func discardDraft() async {
        autosaveTask?.cancel()
        guard let id = draftID else { return }
        draftID = nil
        do {
            let _: EmptyResponse = try await client.delete(
                CookieAPIEndpoints.draft(id: id),
                decoder: .cookieCamelCase()
            )
        } catch {
            // Still remove local indicator on explicit discard.
        }
        onDraftDeleted(replyToMessageID)
    }

    /// Sends the email strictly when called from the user's explicit Send tap.
    /// Uses a stable `requestId` per payload so retrying after a transient failure
    /// never double-sends the same message.
    public func send() async -> Bool {
        autosaveTask?.cancel()
        guard canSend else { return false }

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

        let request = SendEmailRequest(
            to: trimmedTo,
            subject: trimmedSubject,
            text: trimmedText,
            replyToMessageId: replyToMessageID,
            requestId: requestID
        )

        do {
            let _: SendEmailResponse = try await client.post(
                CookieAPIEndpoints.send,
                body: request,
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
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
