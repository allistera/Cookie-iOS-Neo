import Foundation
import Observation

@MainActor
@Observable
public final class MessageDetailStore {
    public enum BodyPhase: Equatable {
        case loading
        case loaded(MessageBody, isFromOfflineCache: Bool)
        case offlineUnavailable
        case failed(String)
    }

    public private(set) var email: EmailSummary
    public private(set) var bodyPhase: BodyPhase = .loading
    public private(set) var allowsRemoteImages = false
    public var actionError: String?

    private let client: any MailNetworking
    private let cache: any MailCaching
    private let onMarkedRead: @MainActor (String, Bool) -> Void
    private let onArchived: @MainActor (EmailSummary) -> Void
    private let onSnoozed: @MainActor (String) -> Void
    private var hasMarkedRead = false

    public init(
        email: EmailSummary,
        client: any MailNetworking,
        cache: any MailCaching,
        initialBody: MessageBody? = nil,
        onMarkedRead: @escaping @MainActor (String, Bool) -> Void = { _, _ in },
        onArchived: @escaping @MainActor (EmailSummary) -> Void = { _ in },
        onSnoozed: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.email = email
        self.client = client
        self.cache = cache
        self.onMarkedRead = onMarkedRead
        self.onArchived = onArchived
        self.onSnoozed = onSnoozed
        if let initialBody {
            self.bodyPhase = .loaded(initialBody, isFromOfflineCache: false)
        }
    }

    public var loadedBody: MessageBody? {
        if case .loaded(let body, _) = bodyPhase { return body }
        return nil
    }

    public var keyPoints: [String] {
        KeyPointsExtractor.extract(
            summary: loadedBody?.threadSummary,
            preview: email.aiPreview ?? email.snippet,
            bodyText: loadedBody?.bodyText
        )
    }

    public private(set) var preparedHTML: String?
    private var hasRemoteImages = false
    public var hasBlockedRemoteImages: Bool { !allowsRemoteImages && hasRemoteImages }

    private func display(_ body: MessageBody, cached: Bool) async {
        if preparedHTML == nil || loadedBody?.bodyHtml != body.bodyHtml {
            let prepared = await Self.prepare(body.bodyHtml)
            guard !Task.isCancelled else { return }
            preparedHTML = prepared.html
            hasRemoteImages = prepared.remote
        }
        email.fillMissingEnvelope(from: body)
        bodyPhase = .loaded(body, isFromOfflineCache: cached)
    }

    @concurrent
    private static func prepare(_ html: String?) async -> (html: String?, remote: Bool) {
        guard let html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (nil, false)
        }
        let cleaned = TrackingImages.removingTrackers(from: html)
        return (cleaned, TrackingImages.containsRemoteImage(in: cleaned))
    }

    public func load() async {
        let markReadTask = Task { @MainActor [weak self] in
            await self?.markReadIfNeeded()
        }

        if case .loaded(let body, let fromCache) = bodyPhase, !fromCache {
            await display(body, cached: false)
            await markReadTask.value
            return
        }

        if let cached = await cache.loadBody(id: email.id) {
            await display(cached, cached: true)
        } else {
            bodyPhase = .loading
        }

        do {
            let fetched: MessageBody = try await client.get(CookieAPIEndpoints.message(id: email.id))
            try Task.checkCancellation()
            await cache.saveBody(fetched)
            await display(fetched, cached: false)
        } catch is CancellationError {
            markReadTask.cancel()
            await markReadTask.value
            return
        } catch let error as APIError where error.isOffline {
            if case .loaded = bodyPhase {
                // Keep showing the protected offline copy.
            } else {
                bodyPhase = .offlineUnavailable
            }
        } catch let error as APIError {
            if case .loaded = bodyPhase {
                actionError = error.userMessage
            } else {
                bodyPhase = .failed(error.userMessage)
            }
        } catch {
            if case .loaded = bodyPhase {
                actionError = APIError.transport.userMessage
            } else {
                bodyPhase = .failed(APIError.transport.userMessage)
            }
        }

        await markReadTask.value
    }

    public func showRemoteImages() {
        allowsRemoteImages = true
    }

    public func archive() async -> Bool {
        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, isArchived: true)
            )
            await cache.updateEmailState(id: email.id, isUnread: nil, removeFromAllSegments: true)
            onArchived(email)
            return true
        } catch let error as APIError {
            actionError = error.userMessage
            return false
        } catch {
            actionError = "Couldn’t archive this email. Try again."
            return false
        }
    }

    public func snooze(until date: Date) async -> Bool {
        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, scheduledFor: date)
            )
            await cache.updateEmailState(id: email.id, isUnread: nil, removeFromAllSegments: true)
            onSnoozed(email.id)
            return true
        } catch let error as APIError {
            actionError = error.userMessage
            return false
        } catch {
            actionError = "Couldn’t snooze this email. Try again."
            return false
        }
    }

    public func toggleReadStatus() async {
        let targetUnread = !email.isUnread
        let previous = email.isUnread
        email.isUnread = targetUnread
        onMarkedRead(email.id, targetUnread)

        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, isUnread: targetUnread)
            )
            await cache.updateEmailState(id: email.id, isUnread: targetUnread, removeFromAllSegments: false)
        } catch let error as APIError {
            email.isUnread = previous
            onMarkedRead(email.id, previous)
            actionError = error.userMessage
        } catch {
            email.isUnread = previous
            onMarkedRead(email.id, previous)
            actionError = "Couldn’t update read status. Try again."
        }
    }

    private func markReadIfNeeded() async {
        guard email.isUnread, !hasMarkedRead else { return }
        hasMarkedRead = true
        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, isUnread: false)
            )
            email.isUnread = false
            onMarkedRead(email.id, false)
            await cache.updateEmailState(id: email.id, isUnread: false, removeFromAllSegments: false)
        } catch {
            hasMarkedRead = false
        }
    }
}
