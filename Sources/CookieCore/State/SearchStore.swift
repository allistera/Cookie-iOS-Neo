import Foundation
import Observation

@MainActor
@Observable
public final class SearchStore {
    public enum Phase: Equatable {
        case idle
        case searching
        case loaded(isOfflineResults: Bool)
        case failed(String)
    }

    public var query: String = ""
    public private(set) var results: [EmailSummary] = []
    public private(set) var phase: Phase = .idle

    private let client: any MailNetworking
    private let cache: any MailCaching
    private var searchTask: Task<Void, Never>?

    public init(client: any MailNetworking, cache: any MailCaching) {
        self.client = client
        self.cache = cache
    }

    public func scheduleSearch(debounceNanoseconds: UInt64 = 250_000_000) {
        searchTask?.cancel()
        searchTask = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            phase = .idle
            return
        }

        searchTask = Task { @MainActor [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            await self.executeSearch(trimmed)
        }
    }

    public func searchImmediately() async {
        scheduleSearch(debounceNanoseconds: 0)
        await searchTask?.value
    }

    public func resetForSignOut() {
        searchTask?.cancel()
        searchTask = nil
        query = ""
        results = []
        phase = .idle
    }

    private func executeSearch(_ trimmed: String) async {
        phase = .searching
        do {
            let response: SearchResponse = try await client.get(
                CookieAPIEndpoints.searchMail(query: trimmed)
            )
            try Task.checkCancellation()
            results = response.results
            phase = .loaded(isOfflineResults: false)
        } catch is CancellationError {
            return
        } catch let error as APIError where error.isOffline {
            let matches = await cache.searchCachedEmails(query: trimmed)
            guard !Task.isCancelled else { return }
            results = matches
            phase = .loaded(isOfflineResults: true)
        } catch let error as APIError {
            guard !Task.isCancelled else { return }
            results = []
            phase = .failed(error.userMessage)
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            phase = .failed(APIError.transport.userMessage)
        }
    }
}
