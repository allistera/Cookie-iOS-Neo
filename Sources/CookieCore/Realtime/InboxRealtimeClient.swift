import Foundation

private struct WebSocketTicketResponse: Decodable, Sendable {
    let ticket: String
}

/// Content-free WebSocket listener against Cookie's `InboxHub` Durable Object so
/// read state, archives, and incoming mail stay in step with Cookie Desktop & Web.
public final class InboxRealtimeClient: @unchecked Sendable {
    private let client: any MailNetworking
    private let onInboxChanged: @Sendable () async -> Void
    private var task: Task<Void, Never>?

    public init(
        client: any MailNetworking,
        onInboxChanged: @escaping @Sendable () async -> Void
    ) {
        self.client = client
        self.onInboxChanged = onInboxChanged
    }

    public func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            await self?.runLoop()
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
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
                    await onInboxChanged()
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
