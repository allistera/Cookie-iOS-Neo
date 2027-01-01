import Foundation
import Observation

public enum CredentialsFailure: Error, Equatable, Sendable {
    case cancelled
    case signInRequired
    case transient
}

public struct UserProfile: Equatable, Sendable {
    public let name: String
    public let email: String?

    public init(name: String, email: String?) {
        self.name = name
        self.email = email
    }

    public var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "C" }
        return String(first).uppercased()
    }
}

@MainActor
public protocol CredentialsSource: AnyObject {
    var hasStoredCredentials: Bool { get }
    func storedProfile() -> UserProfile?
    func signIn() async throws
    func accessToken() async throws -> String
    func renewedAccessToken() async throws -> String
    func clear() throws
    func endWebSession() async
}

@MainActor
@Observable
public final class Session {
    public enum State: Equatable {
        case signedOut(notice: String?)
        case signingIn
        case signedIn(UserProfile)
    }

    public private(set) var state: State
    public private(set) var authGeneration: UInt64 = 0

    @ObservationIgnored public var onSessionEnd: (@MainActor () async -> Void)?
    private var isEnding = false
    private let source: any CredentialsSource
    private let defaults: UserDefaults
    private let signedOutKey = "cookie.session.explicitlySignedOut"
    private let onClearProtectedData: @Sendable () async -> Void

    public init(
        source: any CredentialsSource,
        defaults: UserDefaults = .standard,
        onClearProtectedData: @escaping @Sendable () async -> Void = {}
    ) {
        self.source = source
        self.defaults = defaults
        self.onClearProtectedData = onClearProtectedData

        let explicitlySignedOut = defaults.bool(forKey: signedOutKey)
        if !explicitlySignedOut, source.hasStoredCredentials {
            let profile = source.storedProfile() ?? UserProfile(name: "Cookie", email: nil)
            self.state = .signedIn(profile)
        } else {
            self.state = .signedOut(notice: nil)
        }
    }

    public var tokenProvider: TokenProvider {
        TokenProvider(
            current: { [weak self] in
                guard let self else { throw APIError.unauthorised }
                return try await self.accessToken()
            },
            renewed: { [weak self] in
                guard let self else { throw APIError.unauthorised }
                return try await self.renewAccessToken()
            },
            invalidate: { [weak self] in
                await self?.invalidate()
            },
            generation: { [weak self] in
                await self?.authGeneration ?? 0
            },
            invalidateIfCurrent: { [weak self] generation in
                await self?.invalidate(ifCurrentGeneration: generation)
            }
        )
    }

    public func signIn() async {
        guard case .signedOut = state else { return }
        state = .signingIn
        do {
            try await source.signIn()
            defaults.set(false, forKey: signedOutKey)
            authGeneration &+= 1
            let profile = source.storedProfile() ?? UserProfile(name: "Cookie", email: nil)
            state = .signedIn(profile)
        } catch let failure as CredentialsFailure where failure == .cancelled {
            state = .signedOut(notice: nil)
        } catch {
            state = .signedOut(notice: "Sign-in didn’t finish. Try again.")
        }
    }

    public func signOut() async {
        await endSession(notice: nil)
    }

    private func endSession(notice: String?) async {
        guard case .signedIn = state, !isEnding else { return }
        isEnding = true
        authGeneration &+= 1
        defaults.set(true, forKey: signedOutKey)
        try? source.clear()
        await onSessionEnd?()
        await onClearProtectedData()
        state = .signedOut(notice: notice)
        isEnding = false
        if notice == nil { await source.endWebSession() }
    }

    public func accessToken() async throws -> String {
        guard case .signedIn = state, !isEnding else { throw APIError.unauthorised }
        let generation = authGeneration
        do {
            let value = try await source.accessToken()
            guard generation == authGeneration else { throw APIError.unauthorised }
            return value
        } catch let failure as CredentialsFailure where failure == .signInRequired {
            await invalidate(ifCurrentGeneration: generation)
            throw APIError.unauthorised
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.transport
        }
    }

    public func renewAccessToken() async throws -> String {
        guard case .signedIn = state, !isEnding else { throw APIError.unauthorised }
        let generation = authGeneration
        do {
            let value = try await source.renewedAccessToken()
            guard generation == authGeneration else { throw APIError.unauthorised }
            return value
        } catch let failure as CredentialsFailure where failure == .signInRequired {
            await invalidate(ifCurrentGeneration: generation)
            throw APIError.unauthorised
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.transport
        }
    }

    public func invalidate() async {
        await invalidate(ifCurrentGeneration: authGeneration)
    }

    public func invalidate(ifCurrentGeneration expected: UInt64) async {
        guard expected == authGeneration else { return }
        await endSession(notice: "Your session expired. Sign in again.")
    }
}
