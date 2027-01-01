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

    private var staleSegments = Set<MailSegment>()
    private var mutations: [String: UUID] = [:]
    private var pageRevision: [MailSegment: UUID] = [:]
    private var removalEpoch: UInt64 = 0
    private var removedAtEpoch: [String: UInt64] = [:]
    private(set) var sessionID = UUID()
    private let pauseDate: @MainActor () -> Date?
    private let client: any MailNetworking
    private let cache: any MailCaching
    private let now: @Sendable () -> Date
    private var inFlightTasks: [MailSegment: Task<Void, Never>] = [:]
    private var undoDismissTask: Task<Void, Never>?

    public init(
        client: any MailNetworking,
        cache: any MailCaching,
        pauseDate: @escaping @MainActor () -> Date? = { nil },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.cache = cache
        self.pauseDate = pauseDate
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
        var rows = emailsBySegment[segment] ?? []
        if let cutoff = pauseDate() { rows = rows.filter { $0.sentAt <= cutoff } }
        if segment == .feed {
            let reference = now()
            return rows.filter { !$0.isSent && $0.isFromToday(relativeTo: reference) }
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
        if phase(for: target) == .idle || staleSegments.contains(target) {
            await refresh(segment: target)
        }
    }

    public func refresh(segment: MailSegment? = nil) async {
        let target = segment ?? selectedSegment
        staleSegments.remove(target)
        pageRevision[target] = UUID()
        inFlightTasks[target]?.cancel()

        let task = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            await self.performRefresh(segment: target)
        }
        inFlightTasks[target] = task
        await task.value
    }

    private func performRefresh(segment: MailSegment) async {
        let removalEpochAtStart = removalEpoch
        let existing = emailsBySegment[segment] ?? []
        var loadedCache = false
        if existing.isEmpty {
            let cached = await cache.loadEmails(for: segment)
            guard !Task.isCancelled else { return }
            if let cached, !cached.isEmpty {
                emailsBySegment[segment] = emailsPreservingRemovals(cached, since: removalEpochAtStart)
            }
            loadedCache = true
        }
        if (emailsBySegment[segment] ?? []).isEmpty {
            phaseBySegment[segment] = .loading
        }

        async let draftsRefresh: Void = refreshDraftsBestEffort()

        do {
            let page: EmailsPageResponse = try await client.get(
                CookieAPIEndpoints.emails(
                    segment: segment,
                    before: pauseDate().map { "\(ISO8601Date.format($0))|ffffffff-ffff-ffff-ffff-ffffffffffff" }
                )
            )
            try Task.checkCancellation()
            pageRevision[segment] = UUID()
            let kept = emailsPreservingRemovals(page.emails, since: removalEpochAtStart)
            emailsBySegment[segment] = kept
            nextCursorBySegment[segment] = page.nextCursor
            phaseBySegment[segment] = .loaded
            await cache.saveEmails(kept, for: segment)
        } catch is CancellationError {
            _ = await draftsRefresh
            return
        } catch let error as APIError where error.isOffline {
            if !loadedCache, let cached = await cache.loadEmails(for: segment) {
                guard !Task.isCancelled else { return }
                emailsBySegment[segment] = emailsPreservingRemovals(cached, since: removalEpochAtStart)
            }
            guard !Task.isCancelled else { return }
            let hasData = !(emails(for: segment).isEmpty)
            phaseBySegment[segment] = .offline(hasCachedData: hasData)
        } catch let error as APIError {
            guard !Task.isCancelled else { return }
            if emails(for: segment).isEmpty {
                phaseBySegment[segment] = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phaseBySegment[segment] = .loaded
            }
        } catch {
            guard !Task.isCancelled else { return }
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
        let session = sessionID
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
            guard !Task.isCancelled, session == sessionID else { return }
            replyDraftsByMessageID = byMessage
        } catch {
            return
        }
    }

    public func loadNextPage(in segment: MailSegment) async {
        guard !isLoadingMore, segment == selectedSegment,
            let cursor = nextCursorBySegment[segment] ?? nil, !cursor.isEmpty
        else { return }
        let revision = pageRevision[segment]
        let session = sessionID
        isLoadingMore = true
        defer { if session == sessionID { isLoadingMore = false } }

        do {
            let page: EmailsPageResponse = try await client.get(
                CookieAPIEndpoints.emails(segment: segment, before: cursor)
            )
            guard session == sessionID, pageRevision[segment] == revision else { return }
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
        await remove(email, until: nil, undoTimeout: undoTimeoutNanoseconds)
    }

    private func remove(_ email: EmailSummary, until date: Date?, undoTimeout: UInt64) async -> Bool {
        let id = email.id
        guard mutations[id] == nil else { return false }
        let operation = UUID()
        mutations[id] = operation
        defer { if mutations[id] == operation { mutations[id] = nil } }
        let original = UndoableArchive(email: email, locations: captureLocations(for: id))
        removeLocally(id: id)
        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: id, isArchived: date == nil ? true : nil, scheduledFor: date)
            )
            guard mutations[id] == operation else { return false }
            removeLocally(id: id)
            await cache.updateEmailState(id: id, isUnread: nil, removeFromAllSegments: true)
            guard mutations[id] == operation else { return false }
            if date == nil { presentUndoArchive(original, timeoutNanoseconds: undoTimeout) }
            return true
        } catch {
            guard mutations[id] == operation else { return false }
            if !original.locations.isEmpty { restore(original) }
            actionError = (error as? APIError ?? .transport).userMessage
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
        let id = undoable.email.id
        guard mutations[id] == nil else { return false }
        let operation = UUID()
        mutations[id] = operation
        defer { if mutations[id] == operation { mutations[id] = nil } }
        dismissUndoArchive()
        restore(undoable)

        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: undoable.email.id, isArchived: false)
            )
            guard mutations[id] == operation else { return false }
            restore(undoable)
            for (segment, _) in undoable.locations {
                guard mutations[id] == operation else { return false }
                if let updated = emailsBySegment[segment] {
                    await cache.saveEmails(updated, for: segment)
                }
            }
            return true
        } catch {
            guard mutations[id] == operation else { return false }
            removeLocally(id: id)
            actionError = (error as? APIError ?? .transport).userMessage
            return false
        }
    }

    public func dismissUndoArchive() {
        undoDismissTask?.cancel()
        undoDismissTask = nil
        pendingUndoArchive = nil
    }

    public func snooze(_ email: EmailSummary, until date: Date) async -> Bool {
        await remove(email, until: date, undoTimeout: 0)
    }

    public func setUnread(_ email: EmailSummary, isUnread: Bool) async -> Bool {
        let id = email.id
        guard mutations[id] == nil else { return false }
        let operation = UUID()
        mutations[id] = operation
        defer { if mutations[id] == operation { mutations[id] = nil } }
        applyReadLocally(id: id, isUnread: isUnread)
        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages, body: MessagePatchRequest(id: id, isUnread: isUnread)
            )
            guard mutations[id] == operation else { return false }
            applyReadLocally(id: id, isUnread: isUnread)
            await cache.updateEmailState(id: id, isUnread: isUnread, removeFromAllSegments: false)
            return mutations[id] == operation
        } catch {
            guard mutations[id] == operation else { return false }
            applyReadLocally(id: id, isUnread: email.isUnread)
            actionError = (error as? APIError ?? .transport).userMessage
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
        noteRemoval(id: id)
        for segment in MailSegment.allCases {
            guard var rows = emailsBySegment[segment] else { continue }
            rows.removeAll { $0.id == id }
            emailsBySegment[segment] = rows
        }
    }

    public func invalidateSegments() {
        staleSegments = Set(MailSegment.allCases)
    }

    public func handleRealtimeUpdate() async {
        invalidateSegments()
        if pauseDate() == nil { await refresh(segment: selectedSegment) }
    }

    public func resetForSignOut() {
        for task in inFlightTasks.values { task.cancel() }
        inFlightTasks.removeAll()
        sessionID = UUID()
        pageRevision.removeAll()
        mutations.removeAll()
        removalEpoch = 0
        removedAtEpoch.removeAll()
        staleSegments.removeAll()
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
        noteRestore(id: undoable.email.id)
        if undoable.locations.isEmpty {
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

    private func noteRemoval(id: String) {
        removalEpoch += 1
        removedAtEpoch[id] = removalEpoch
    }

    private func noteRestore(id: String) {
        removedAtEpoch.removeValue(forKey: id)
    }

    private func emailsPreservingRemovals(_ emails: [EmailSummary], since epoch: UInt64) -> [EmailSummary] {
        emails.filter { email in
            guard let removedAt = removedAtEpoch[email.id] else { return true }
            return removedAt <= epoch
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
