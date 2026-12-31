import SwiftUI

struct SearchView: View {
    @Bindable var searchStore: SearchStore
    let mailStore: MailStore
    let todayStore: TodayStore
    let planStore: PlanStore
    let documentsStore: DocumentsStore
    let client: any MailNetworking
    let cache: any MailCaching
    let onSelectSegment: (MailSegment) -> Void
    let onOpenProjects: () -> Void
    let onOpenAutomations: () -> Void

    @State private var showComposeSheet = false
    @State private var showNewTaskSheet = false
    @State private var showAddDocumentSheet = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        NavigationStack {
            content
                .background(CookieColor.page.ignoresSafeArea())
                .navigationTitle("Search")
                .navigationBarTitleDisplayMode(.large)
                .searchable(
                    text: $searchStore.query,
                    placement: .automatic,
                    prompt: "Find or create anything"
                )
                .onChange(of: searchStore.query) { _, _ in
                    searchStore.scheduleSearch()
                }
                .onSubmit(of: .search) {
                    Task { await searchStore.searchImmediately() }
                }
                .navigationDestination(for: EmailSummary.self) { email in
                    MessageDetailView(
                        email: email,
                        client: client,
                        cache: cache,
                        mailStore: mailStore,
                        todayStore: todayStore
                    )
                }
                .sheet(isPresented: $showComposeSheet) {
                    ReplySheet(mode: .compose, client: client, mailStore: mailStore)
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                }
                .sheet(isPresented: $showNewTaskSheet) {
                    NewTaskSheet(planStore: planStore) {
                        Task { await todayStore.refresh() }
                    }
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
                .sheet(isPresented: $showAddDocumentSheet) {
                    AddDocumentSheet(documentsStore: documentsStore)
                        .presentationDetents([.medium])
                        .presentationDragIndicator(.visible)
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch searchStore.phase {
        case .idle:
            List {
                Section("Create") {
                    shortcutButton("Email") { showComposeSheet = true }
                    shortcutButton("Task") { showNewTaskSheet = true }
                    shortcutButton("Document") {
                        Task { await documentsStore.loadIfNeeded() }
                        showAddDocumentSheet = true
                    }
                    shortcutButton("Automation", action: onOpenAutomations)
                }

                Section("Go to") {
                    NavigationLink {
                        CatchUpView(
                            client: client,
                            cache: cache,
                            mailStore: mailStore,
                            todayStore: todayStore
                        )
                    } label: {
                        Text("Catch up")
                            .font(.body)
                            .foregroundStyle(CookieColor.forest)
                            .frame(minHeight: 44)
                    }
                    .listRowBackground(CookieColor.card)

                    shortcutButton("Projects", action: onOpenProjects)

                    NavigationLink {
                        DocumentsView(documentsStore: documentsStore)
                    } label: {
                        Text("Documents")
                            .font(.body)
                            .foregroundStyle(CookieColor.forest)
                            .frame(minHeight: 44)
                    }
                    .listRowBackground(CookieColor.card)
                    .accessibilityIdentifier("search-go-to-documents")

                    ForEach(MailSegment.allCases) { segment in
                        shortcutButton(segment.title) { onSelectSegment(segment) }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .accessibilityIdentifier("search-idle-list")

        case .searching:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Searching emails…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("search-loading-state")

        case .loaded(let isOfflineResults):
            if searchStore.results.isEmpty {
                ContentUnavailableView.search(text: searchStore.query)
                    .accessibilityIdentifier("search-empty-state")
            } else {
                VStack(spacing: 0) {
                    if isOfflineResults {
                        HStack(spacing: 8) {
                            Image(systemName: "wifi.slash")
                                .foregroundStyle(CookieColor.forest)
                            Text("Offline — showing saved matches")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(CookieColor.forest)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(reduceTransparency ? CookieColor.cream : CookieColor.sage.opacity(0.75))
                        .accessibilityIdentifier("search-offline-banner")
                    }

                    List(searchStore.results) { email in
                        NavigationLink(value: email) {
                            EmailRowView(
                                email: email,
                                hasReplyReady: mailStore.hasReplyReady(for: email.id)
                            )
                        }
                        .listRowBackground(CookieColor.page)
                        .listRowSeparatorTint(CookieColor.hairline)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .accessibilityIdentifier("search-results-list")
                }
            }

        case .failed(let message):
            ContentUnavailableView {
                Label("Search unavailable", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") {
                    Task { await searchStore.searchImmediately() }
                }
                .buttonStyle(.borderedProminent)
                .tint(CookieColor.forest)
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("search-error-state")
        }
    }

    private func shortcutButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.body)
                    .foregroundStyle(CookieColor.forest)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CookieColor.secondaryText)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .listRowBackground(CookieColor.card)
    }
}
