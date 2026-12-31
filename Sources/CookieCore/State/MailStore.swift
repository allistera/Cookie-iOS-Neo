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
    public private(set) var isLoadingMore = false
    public var actionError: String?

    private let client: any MailNetworking
    private let cache: any MailCaching
    private let now: @Sendable () -> Date
    private var inFlightTasks: [MailSegment: Task<Void, Never>] = [:]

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
        if existing.isEmpty {
            if let cached = await cache.loadEmails(for: segment), !cached.isEmpty {
                emailsBySegment[segment] = cached
            }
        }
        if (emailsBySegment[segment] ?? []).isEmpty {
            phaseBySegment[segment] = .loading
        }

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
            return
        } catch let error as APIError where error.isOffline {
            let cached = await cache.loadEmails(for: segment)
            if let cached {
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

    public func archive(_ email: EmailSummary) async -> Bool {
        let snapshots = emailsBySegment
        removeLocally(id: email.id)

        do {
            let _: EmptyResponse = try await client.patch(
                CookieAPIEndpoints.messages,
                body: MessagePatchRequest(id: email.id, isArchived: true)
            )
            await cache.updateEmailState(id: email.id, isUnread: nil, removeFromAllSegments: true)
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
}
