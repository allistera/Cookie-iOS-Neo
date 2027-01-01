import Foundation
import Observation

@MainActor
@Observable
public final class AutomationsStore {
    public enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case offline
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var automations: [AutomationItem] = []
    public var draftPrompt: String = ""
    public private(set) var isCreating = false
    public var actionError: String?

    public private(set) var pendingIDs: Set<String> = []
    private var sessionID = UUID()
    private var refreshID = UUID()
    private let client: any MailNetworking

    public init(client: any MailNetworking) {
        self.client = client
    }

    public var runningCount: Int {
        automations.filter(\.enabled).count
    }

    public func loadIfNeeded() async {
        if phase == .idle {
            await refresh()
        }
    }

    public func refresh() async {
        let request = UUID()
        refreshID = request
        if phase == .idle {
            phase = .loading
        }

        do {
            let response: AutomationsResponse = try await client.get(
                CookieAPIEndpoints.automations,
                decoder: .cookieCamelCase()
            )
            try Task.checkCancellation()
            guard request == refreshID else { return }
            automations = response.automations
            phase = .loaded
        } catch is CancellationError {
            guard request == refreshID else { return }
            if phase == .loading { phase = .idle }
            return
        } catch let error as APIError where error.isOffline {
            guard request == refreshID else { return }
            if automations.isEmpty {
                phase = .offline
            } else {
                phase = .loaded
            }
        } catch let error as APIError {
            guard request == refreshID else { return }
            if automations.isEmpty {
                phase = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phase = .loaded
            }
        } catch {
            guard request == refreshID else { return }
            if automations.isEmpty {
                phase = .failed(APIError.transport.userMessage)
            } else {
                actionError = APIError.transport.userMessage
                phase = .loaded
            }
        }
    }

    public func setEnabled(_ automation: AutomationItem, enabled: Bool) async -> Bool {
        guard let index = automations.firstIndex(where: { $0.id == automation.id }) else {
            return false
        }
        guard pendingIDs.insert(automation.id).inserted else { return false }
        let session = sessionID
        defer { if sessionID == session { pendingIDs.remove(automation.id) } }
        let previous = automations[index].enabled
        automations[index].enabled = enabled

        do {
            let response: AutomationSingleResponse = try await client.patch(
                CookieAPIEndpoints.automations,
                body: UpdateAutomationRequest(id: automation.id, enabled: enabled),
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            guard sessionID == session, response.automation.id == automation.id,
                let current = automations.firstIndex(where: { $0.id == automation.id })
            else { return false }
            automations[current] = response.automation
            return true
        } catch {
            guard sessionID == session else { return false }
            if let current = automations.firstIndex(where: { $0.id == automation.id }),
                automations[current].enabled == enabled
            {
                automations[current].enabled = previous
            }
            actionError = (error as? APIError)?.userMessage ?? "Couldn’t update that automation. Try again."
            return false
        }
    }

    public func createFromNaturalLanguage() async -> Bool {
        let trimmed = draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isCreating else { return false }

        isCreating = true
        let session = sessionID
        defer { if sessionID == session { isCreating = false } }

        let (name, instruction) = Self.splitPrompt(trimmed)

        do {
            let response: AutomationSingleResponse = try await client.post(
                CookieAPIEndpoints.automations,
                body: CreateAutomationRequest(name: name, instruction: instruction),
                encoder: .cookieCamelCase(),
                decoder: .cookieCamelCase()
            )
            guard session == sessionID else { return false }
            automations.removeAll { $0.id == response.automation.id }
            automations.append(response.automation)
            draftPrompt = ""
            return true
        } catch let error as APIError {
            guard session == sessionID else { return false }
            actionError = error.userMessage
            return false
        } catch {
            guard session == sessionID else { return false }
            actionError = "Couldn’t add that automation. Try again."
            return false
        }
    }

    public func resetForSignOut() {
        sessionID = UUID()
        refreshID = UUID()
        phase = .idle
        automations = []
        pendingIDs.removeAll()
        draftPrompt = ""
        isCreating = false
        actionError = nil
    }

    public static func splitPrompt(_ raw: String) -> (name: String, instruction: String) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let separators = [", ", " -> ", " — ", ": "]
        for separator in separators {
            if let range = cleaned.range(of: separator) {
                let first = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let rest = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !first.isEmpty && !rest.isEmpty {
                    // The event fires on every email. Keep its condition in the instruction.
                    return (String(first.prefix(120)), String(cleaned.prefix(2000)))
                }
            }
        }
        return (String(cleaned.prefix(120)), String(cleaned.prefix(2000)))
    }
}
