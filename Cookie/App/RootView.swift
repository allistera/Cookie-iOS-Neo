import SwiftUI

enum AppTab: Hashable {
    case today
    case mail
    case plan
    case automations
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
                            onSignOut: handleSignOut,
                            onOpenToday: { selectedTab = .today }
                        )
                    }

                    Tab("Plan", systemImage: "calendar", value: AppTab.plan) {
                        PlanView(
                            planStore: environment.planStore,
                            todayStore: environment.todayStore
                        )
                    }

                    Tab("Automations", systemImage: "bolt", value: AppTab.automations) {
                        AutomationsView(automationsStore: environment.automationsStore)
                    }

                    Tab(value: AppTab.search, role: .search) {
                        SearchView(
                            searchStore: environment.searchStore,
                            mailStore: environment.mailStore,
                            todayStore: environment.todayStore,
                            planStore: environment.planStore,
                            documentsStore: environment.documentsStore,
                            client: environment.client,
                            cache: environment.cache,
                            onSelectSegment: { segment in
                                environment.mailStore.selectedSegment = segment
                                selectedTab = .mail
                            },
                            onOpenProjects: {
                                environment.planStore.selectedSegment = .projects
                                selectedTab = .plan
                            },
                            onOpenAutomations: {
                                selectedTab = .automations
                            }
                        )
                    }
                }
                .tint(CookieColor.forest)
                .task {
                    await environment.realtimeClient?.start()
                }
                .onChange(of: environment.session.state) { _, newState in
                    if case .signedOut = newState {
                        environment.resetAllStoresForSignOut()
                        Task { await environment.realtimeClient?.stop() }
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        Task {
                            await environment.realtimeClient?.start()
                            await environment.todayStore.refresh()
                            await environment.mailStore.refresh()
                            await environment.planStore.refresh()
                        }
                    case .background:
                        Task { await environment.realtimeClient?.stop() }
                    default:
                        break
                    }
                }
            }
        }
    }

    private func handleSignOut() {
        environment.resetAllStoresForSignOut()
        Task {
            await environment.realtimeClient?.stop()
            await environment.session.signOut()
        }
    }
}
