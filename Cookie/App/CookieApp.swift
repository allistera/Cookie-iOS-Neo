import SwiftUI

@main
struct CookieApp: App {
    @State private var environment = AppEnvironment.live()

    var body: some Scene {
        WindowGroup {
            RootView(environment: environment)
        }
    }
}

@MainActor
final class AppEnvironment {
    let session: Session
    let cache: OfflineMailCache
    let client: any MailNetworking
    let mailStore: MailStore
    let todayStore: TodayStore
    let planStore: PlanStore
    let automationsStore: AutomationsStore
    let documentsStore: DocumentsStore
    let searchStore: SearchStore
    private(set) var realtimeClient: InboxRealtimeClient?
    var activeTab: AppTab = .today

    init(
        session: Session,
        cache: OfflineMailCache,
        client: any MailNetworking,
        defaults: UserDefaults = .standard,
        enableRealtime: Bool
    ) {
        self.session = session
        self.cache = cache
        self.client = client
        let todayStore = TodayStore(client: client, cache: cache, defaults: defaults)
        let mailStore = MailStore(client: client, cache: cache, pauseDate: { todayStore.pausedAt })
        let planStore = PlanStore(client: client)
        self.mailStore = mailStore
        self.todayStore = todayStore
        self.planStore = planStore
        self.automationsStore = AutomationsStore(client: client)
        self.documentsStore = DocumentsStore(client: client)
        self.searchStore = SearchStore(client: client, cache: cache)
        if enableRealtime {
            realtimeClient = InboxRealtimeClient(client: client) { [weak self] in
                await self?.refreshVisibleTab()
            }
        }
        session.onSessionEnd = { [weak self] in
            self?.resetAllStoresForSignOut()
            await self?.realtimeClient?.stop()
        }
    }

    // InboxHub notifications carry no resource IDs. Defer hidden tabs to their next appearance.
    func refreshVisibleTab() async {
        guard !Task.isCancelled, case .signedIn = session.state else { return }
        todayStore.invalidate()
        planStore.invalidate()
        mailStore.invalidateSegments()
        switch activeTab {
        case .today: await todayStore.refresh()
        case .plan: await planStore.refresh()
        case .mail where !todayStore.isPaused: await mailStore.refresh()
        default: break
        }
    }

    func resetAllStoresForSignOut() {
        mailStore.resetForSignOut()
        todayStore.resetForSignOut()
        planStore.resetForSignOut()
        automationsStore.resetForSignOut()
        documentsStore.resetForSignOut()
        searchStore.resetForSignOut()
    }

    static func live() -> AppEnvironment {
        if UITestLaunchConfig.isEnabled {
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("CookieUITests-\(UUID().uuidString)", isDirectory: true)
            let cache = OfflineMailCache(directoryURL: tempDir)
            let defaults = UserDefaults(suiteName: "com.cookie.ios.uitests") ?? .standard
            defaults.removePersistentDomain(forName: "com.cookie.ios.uitests")
            if UITestLaunchConfig.isReturningAfterAway {
                let awayAt = Date().addingTimeInterval(-13 * 3600)
                defaults.set(ISO8601Date.format(awayAt), forKey: TodayStore.lastActiveDefaultsKey)
            }
            let source = UITestCredentialsSource(signedIn: !UITestLaunchConfig.startsSignedOut)
            let session = Session(source: source, defaults: defaults) {
                await cache.clearAll()
            }
            let client = UITestMailClient(
                emptyInbox: UITestLaunchConfig.isEmptyInbox,
                offline: UITestLaunchConfig.isOfflineMode
            )
            return AppEnvironment(
                session: session,
                cache: cache,
                client: client,
                defaults: defaults,
                enableRealtime: false
            )
        }

        let cache = OfflineMailCache()
        let source = Auth0CredentialsSource()
        let session = Session(source: source) {
            await cache.clearAll()
        }
        let client = APIClient(tokens: session.tokenProvider)
        return AppEnvironment(session: session, cache: cache, client: client, enableRealtime: true)
    }
}
