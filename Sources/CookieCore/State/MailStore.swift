import Foundation
import Observation

@MainActor
@Observable
public final class MailStore {
    public enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case offline(hasCachedData: Bool)
        case failed(String)
    }

    public var selectedSegment: MailSegment = .needsYou
    public private(set) var emailsBySegment: [MailSegment: [EmailSummary]] = [:]
    public private(set) var nextCursorBySegment: [MailSegment: String?] = [:]
    public private(set) var phaseBySegment: [MailSegment: Phase] = [:]
    public private(set) var replyDraftsByMessageID: [String: DraftSummary] = [:]
    public private(set) var pendingUndoArchive: UndoableArchive?
    public private(set) var isLoadingMore = false
    public var actionError: String?

    private let client: any MailNetworking
    private let cache: any MailCaching
    private let now: @Sendable () -> Date
    private var inFlightTasks: [MailSegment: Task<Void, Never>] = [:]
    private var undoDismissTask: Task<Void, Never>?

    public init(
        client: any MailNetworking,
        cache: any MailCaching,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.cache = cache
        self.now = now
    }

    public var currentEmails: [EmailSummary] {
        emails(for: selectedSegment)
    }

    public var currentPhase: Phase {
        phase(for: selectedSegment)
    }

    public var isOffline: Bool {
        if case .offline = currentPhase { return true }
        return false
    }

    public func emails(for segment: MailSegment) -> [EmailSummary] {
        let rows = emailsBySegment[segment] ?? []
        if segment == .feed {
            let reference = now()
            return rows.filter { $0.isFromToday(relativeTo: reference) }
        }
        return rows
    }

    public func phase(for segment: MailSegment) -> Phase {
        phaseBySegment[segment] ?? .idle
    }

    public func replyDraft(for messageID: String) -> DraftSummary? {
        replyDraftsByMessageID[messageID]
    }

    public func hasReplyReady(for messageID: String) -> Bool {
        replyDraftsByMessageID[messageID] != nil
    }

    public func hasMore(for segment: MailSegment) -> Bool {
        nextCursorBySegment[segment] != nil && !(nextCursorBySegment[segment]??.isEmpty ?? true)
    }

    public func loadIfNeeded(segment: MailSegment? = nil) async {
        let target = segment ?? selectedSegment
        if phase(for: target) == .idle {
            await refresh(segment: target)
        }
    }

    public func refresh(segment: MailSegment? = nil) async {
        let target = segment ?? selectedSegment
        inFlightTasks[target]?.cancel()

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefresh(segment: target)
        }
        inFlightTasks[target] = task
        await task.value
    }

    private func performRefresh(segment: MailSegment) async {
        let existing = emailsBySegment[segment] ?? []
        var loadedCache = false
        if existing.isEmpty {
            if let cached = await cache.loadEmails(for: segment), !cached.isEmpty {
                emailsBySegment[segment] = cached
            }
            loadedCache = true
        }
        if (emailsBySegment[segment] ?? []).isEmpty {
            phaseBySegment[segment] = .loading
        }

        async let draftsRefresh: Void = refreshDraftsBestEffort()

        do {
            let page: EmailsPageResponse = try await client.get(
                CookieAPIEndpoints.emails(segment: segment)
            )
            try Task.checkCancellation()
            emailsBySegment[segment] = page.emails
            nextCursorBySegment[segment] = page.nextCursor
            phaseBySegment[segment] = .loaded
            await cache.saveEmails(page.emails, for: segment)
        } catch is CancellationError {
            _ = await draftsRefresh
            return
        } catch let error as APIError where error.isOffline {
            if !loadedCache, let cached = await cache.loadEmails(for: segment) {
                emailsBySegment[segment] = cached
            }
            let hasData = !(emails(for: segment).isEmpty)
            phaseBySegment[segment] = .offline(hasCachedData: hasData)
        } catch let error as APIError {
            if emails(for: segment).isEmpty {
                phaseBySegment[segment] = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phaseBySegment[segment] = .loaded
            }
        } catch {
            if emails(for: segment).isEmpty {
                phaseBySegment[segment] = .failed(APIError.transport.userMessage)
            } else {
                actionError = APIError.transport.userMessage
                phaseBySegment[segment] = .loaded
            }
        }

        _ = await draftsRefresh
    }

    public func refreshDraftsBestEffort() async {
        do {
            let response: DraftListResponse = try await client.get(
                CookieAPIEndpoints.drafts,
                decoder: .cookieCamelCase()
            )
            var byMessage: [String: DraftSummary] = [:]
            for draft in response.drafts {
                if let replyTo = draft.replyToMessageId, byMessage[replyTo] == nil {
                    byMessage[replyTo] = draft
                }
            }
            replyDraftsByMessageID = byMessage
        } catch {
            return
        }
    }

    public func loadMoreIfNeeded(currentEmailID: String) async {
        let segment = selectedSegment
        let rows = emails(for: segment)
        guard !isLoadingMore,
              let cursor = nextCursorBySegment[segment] ?? nil,
              !cursor.isEmpty,
              rows.last?.id == currentEmailID
        else { return }

        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let page: EmailsPageResponse = try await client.get(
                CookieAPIEndpoints.emails(segment: segment, before: cursor)
            )
            var merged = emailsBySegment[segment] ?? []
            let existingIDs = Set(merged.map(\.id))
            merged.append(contentsOf: page.emails.filter { !existingIDs.contains($0.id) })
            emailsBySegment[segment] = merged
            nextCursorBySegment[segment] = page.nextCursor
            await cache.saveEmails(merged, for: segment)
        } catch {
            return
        }
    }

    public func archive(_ email: EmailSummary, undoTimeoutNanoseconds: UInt64 = 6_000_000_000) async -> Bool {
        let snapshots = emailsBySegment
        let locations = captureLocations(for: email.id)
        removeLocally(id: email.id)

        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, isArchived: true)
            )
            await cache.updateEmailState(id: email.id, isUnread: nil, removeFromAllSegments: true)
            presentUndoArchive(
                UndoableArchive(email: email, locations: locations),
                timeoutNanoseconds: undoTimeoutNanoseconds
            )
            return true
        } catch let error as APIError {
            emailsBySegment = snapshots
            actionError = error.userMessage
            return false
        } catch {
            emailsBySegment = snapshots
            actionError = "Couldn’t archive that email. Try again."
            return false
        }
    }

    /// Used when an email was archived from `MessageDetailView` so the same
    /// Undo banner appears back in `MailView`.
    public func recordArchivedExternally(
        _ email: EmailSummary,
        undoTimeoutNanoseconds: UInt64 = 6_000_000_000
    ) {
        let locations = captureLocations(for: email.id)
        removeLocally(id: email.id)
        presentUndoArchive(
            UndoableArchive(email: email, locations: locations),
            timeoutNanoseconds: undoTimeoutNanoseconds
        )
    }

    public func undoLastArchive() async -> Bool {
        guard let undoable = pendingUndoArchive else { return false }
        dismissUndoArchive()

        let snapshots = emailsBySegment
        restore(undoable)

        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: undoable.email.id, isArchived: false)
            )
            for (segment, _) in undoable.locations {
                if let updated = emailsBySegment[segment] {
                    await cache.saveEmails(updated, for: segment)
                }
            }
            return true
        } catch let error as APIError {
            emailsBySegment = snapshots
            actionError = error.userMessage
            return false
        } catch {
            emailsBySegment = snapshots
            actionError = "Couldn’t undo archive. Try again."
            return false
        }
    }

    public func dismissUndoArchive() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        pendingUndoArchive = nil
    }

    public func snooze(_ email: EmailSummary, until date: Date) async -> Bool {
        let snapshots = emailsBySegment
        removeLocally(id: email.id)

        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, scheduledFor: date)
            )
            await cache.updateEmailState(id: email.id, isUnread: nil, removeFromAllSegments: true)
            return true
        } catch let error as APIError {
            emailsBySegment = snapshots
            actionError = error.userMessage
            return false
        } catch {
            emailsBySegment = snapshots
            actionError = "Couldn’t snooze that email. Try again."
            return false
        }
    }

    public func setUnread(_ email: EmailSummary, isUnread: Bool) async -> Bool {
        let snapshots = emailsBySegment
        applyReadLocally(id: email.id, isUnread: isUnread)

        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, isUnread: isUnread)
            )
            await cache.updateEmailState(id: email.id, isUnread: isUnread, removeFromAllSegments: false)
            return true
        } catch let error as APIError {
            emailsBySegment = snapshots
            actionError = error.userMessage
            return false
        } catch {
            emailsBySegment = snapshots
            actionError = "Couldn’t update read status. Try again."
            return false
        }
    }

    public func setReplyDraftLocally(_ draft: DraftSummary) {
        if let replyTo = draft.replyToMessageId {
            replyDraftsByMessageID[replyTo] = draft
        }
    }

    public func removeReplyDraftLocally(messageID: String) {
        replyDraftsByMessageID.removeValue(forKey: messageID)
    }

    public func applyReadLocally(id: String, isUnread: Bool) {
        for segment in MailSegment.allCases {
            guard var rows = emailsBySegment[segment] else { continue }
            var changed = false
            for index in rows.indices where rows[index].id == id {
                if rows[index].isUnread != isUnread {
                    rows[index].isUnread = isUnread
                    changed = true
                }
            }
            if changed {
                emailsBySegment[segment] = rows
            }
        }
    }

    public func removeLocally(id: String) {
        for segment in MailSegment.allCases {
            guard var rows = emailsBySegment[segment] else { continue }
            rows.removeAll { $0.id == id }
            emailsBySegment[segment] = rows
        }
    }

    public func handleRealtimeUpdate() async {
        await refresh(segment: selectedSegment)
    }

    public func resetForSignOut() {
        for task in inFlightTasks.values { task.cancel() }
        inFlightTasks.removeAll()
        dismissUndoArchive()
        emailsBySegment.removeAll()
        nextCursorBySegment.removeAll()
        phaseBySegment.removeAll()
        replyDraftsByMessageID.removeAll()
        isLoadingMore = false
        actionError = nil
        selectedSegment = .needsYou
    }

    private func captureLocations(for id: String) -> [(segment: MailSegment, index: Int)] {
        var result: [(segment: MailSegment, index: Int)] = []
        for segment in MailSegment.allCases {
            if let rows = emailsBySegment[segment],
               let index = rows.firstIndex(where: { $0.id == id })
            {
                result.append((segment: segment, index: index))
            }
        }
        return result
    }

    private func restore(_ undoable: UndoableArchive) {
        if undoable.locations.isEmpty {
            var rows = emailsBySegment[selectedSegment] ?? []
            if !rows.contains(where: { $0.id == undoable.email.id }) {
                rows.insert(undoable.email, at: 0)
                emailsBySegment[selectedSegment] = rows
            }
            return
        }
        for (segment, index) in undoable.locations {
            var rows = emailsBySegment[segment] ?? []
            guard !rows.contains(where: { $0.id == undoable.email.id }) else { continue }
            let clamped = min(max(0, index), rows.count)
            rows.insert(undoable.email, at: clamped)
            emailsBySegment[segment] = rows
        }
    }

    private func presentUndoArchive(_ undoable: UndoableArchive, timeoutNanoseconds: UInt64) {
        undoDismissTask?.cancel()
        pendingUndoArchive = undoable
        guard timeoutNanoseconds > 0 else { return }
        undoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            guard !Task.isCancelled, let self else { return }
            if self.pendingUndoArchive?.id == undoable.id {
                self.pendingUndoArchive = nil
            }
        }
    }
}
