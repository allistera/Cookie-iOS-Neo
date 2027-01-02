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
                    environment.todayStore.recordAppActive()
                    await environment.realtimeClient?.start()
                }
                .onChange(of: selectedTab, initial: true) { _, tab in
                    environment.activeTab = tab
                }
                .onChange(of: environment.todayStore.pausedAt) { _, pause in
                    environment.mailStore.invalidateSegments()
                    if pause == nil && selectedTab == .mail {
                        Task { await environment.mailStore.refresh() }
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        environment.todayStore.recordAppActive()
                        Task {
                            await environment.realtimeClient?.start()
                            await environment.refreshVisibleTab()
                        }
                    case .background:
                        environment.todayStore.recordAppBackground()
                        Task { await environment.realtimeClient?.stop() }
                    default:
                        break
                    }
                }
            }
        }
        .onChange(of: environment.session.state) { _, state in
            if case .signedOut = state { selectedTab = .today }
        }
    }

    private func handleSignOut() {
        Task { await environment.session.signOut() }
    }
}
