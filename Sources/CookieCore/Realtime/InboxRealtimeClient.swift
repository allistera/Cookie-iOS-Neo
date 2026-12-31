import Foundation

private struct WebSocketTicketResponse: Decodable, Sendable {
    let ticket: String
}

/// Content-free WebSocket listener against Cookie's `InboxHub` Durable Object so
/// read state, archives, and incoming mail stay in step with Cookie Desktop & Web.
/// Actor-isolated to guarantee data-race freedom, with coalescing debounce so
/// incoming message bursts trigger a single refresh.
public actor InboxRealtimeClient {
    private let client: any MailNetworking
    private let onInboxChanged: @Sendable () async -> Void
    private let debounceNanoseconds: UInt64
    private var runTask: Task<Void, Never>?
    private var notifyTask: Task<Void, Never>?

    public init(
        client: any MailNetworking,
        debounceNanoseconds: UInt64 = 500_000_000,
        onInboxChanged: @escaping @Sendable () async -> Void
    ) {
        self.client = client
        self.debounceNanoseconds = debounceNanoseconds
        self.onInboxChanged = onInboxChanged
    }

    public func start() {
        guard runTask == nil else { return }
        runTask = Task { [weak self] in
            await self?.runLoop()
        }
    }

    public func stop() {
        runTask?.cancel()
        runTask = nil
        notifyTask?.cancel()
        notifyTask = nil
    }

    private func scheduleCoalescedRefresh() {
        notifyTask?.cancel()
        let delay = debounceNanoseconds
        let handler = onInboxChanged
        notifyTask = Task {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            await handler()
        }
    }

    private func runLoop() async {
        var backoffSeconds: UInt64 = 2
        while !Task.isCancelled {
            do {
                let ticketResponse: WebSocketTicketResponse = try await client.post(
                    CookieAPIEndpoints.wsTicket,
                    body: EmptyBody()
                )
                guard let url = CookieAPIEndpoints.webSocket(ticket: ticketResponse.ticket).url else {
                    return
                }
                let socket = APIClient.session.webSocketTask(with: url)
                socket.resume()
                backoffSeconds = 2

                while !Task.isCancelled {
                    _ = try await socket.receive()
                    scheduleCoalescedRefresh()
                }
                socket.cancel(with: .normalClosure, reason: nil)
            } catch is CancellationError {
                return
            } catch {
                try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                backoffSeconds = min(backoffSeconds * 2, 30)
            }
        }
    }

    private struct EmptyBody: Encodable, Sendable {}
}
