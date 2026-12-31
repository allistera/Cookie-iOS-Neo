import SwiftUI

enum AppTab: Hashable {
    case today
    case mail
    case search
}

struct RootView: View {
    let environment: AppEnvironment

    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: AppTab = .today

    var body: some View {
        Group {
            switch environment.session.state {
            case .signedOut(let notice):
                SignInView(isSigningIn: false, notice: notice) {
                    Task { await environment.session.signIn() }
                }

            case .signingIn:
                SignInView(isSigningIn: true, notice: nil, onSignIn: {})

            case .signedIn(let profile):
                // Phase 3 shows the working tabs: Today, Mail, and Search.
                TabView(selection: $selectedTab) {
                    Tab("Today", systemImage: "checklist", value: AppTab.today) {
                        TodayView(
                            todayStore: environment.todayStore,
                            mailStore: environment.mailStore,
                            client: environment.client,
                            cache: environment.cache,
                            profile: profile,
                            onSignOut: handleSignOut
                        )
                    }

                    Tab("Mail", systemImage: "envelope", value: AppTab.mail) {
                        MailView(
                            mailStore: environment.mailStore,
                            todayStore: environment.todayStore,
                            client: environment.client,
                            cache: environment.cache,
                            profile: profile,
                            onSignOut: handleSignOut
                        )
                    }

                    Tab(value: AppTab.search, role: .search) {
                        SearchView(
                            searchStore: environment.searchStore,
                            mailStore: environment.mailStore,
                            todayStore: environment.todayStore,
                            client: environment.client,
                            cache: environment.cache,
                            onSelectSegment: { segment in
                                environment.mailStore.selectedSegment = segment
                                selectedTab = .mail
                            }
                        )
                    }
                }
                .tint(CookieColor.forest)
                .task {
                    environment.realtimeClient?.start()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        environment.realtimeClient?.start()
                        Task {
                            await environment.todayStore.refresh()
                            await environment.mailStore.refresh()
                        }
                    case .background:
                        environment.realtimeClient?.stop()
                    default:
                        break
                    }
                }
            }
        }
    }

    private func handleSignOut() {
        environment.realtimeClient?.stop()
        environment.todayStore.clearLocalPauseOnSignOut()
        Task { await environment.session.signOut() }
    }
}
