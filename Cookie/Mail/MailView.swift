import SwiftUI

struct MailView: View {
    @Bindable var mailStore: MailStore
    let client: any MailNetworking
    let cache: any MailCaching
    let profile: UserProfile
    let onSignOut: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var snoozeTarget: EmailSummary?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mailbox", selection: $mailStore.selectedSegment) {
                    ForEach(MailSegment.allCases) { segment in
                        Text(segment.title).tag(segment)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("mail-segment-picker")

                if mailStore.isOffline && !mailStore.currentEmails.isEmpty {
                    offlineBanner
                }

                content
            }
            .background(CookieColor.page.ignoresSafeArea())
            .navigationTitle("Mail")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section(profile.email ?? profile.name) {
                            Button {
                                Task { await mailStore.refresh() }
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise")
                            }

                            Button(role: .destructive, action: onSignOut) {
                                Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        }
                    } label: {
                        Image(systemName: "person.circle")
                            .accessibilityLabel("Account menu for \(profile.name)")
                    }
                    .accessibilityIdentifier("account-menu-button")
                }
            }
            .navigationDestination(for: EmailSummary.self) { email in
                MessageDetailView(
                    email: email,
                    client: client,
                    cache: cache,
                    mailStore: mailStore
                )
            }
            .sheet(item: $snoozeTarget) { email in
                SnoozeSheet(email: email) { targetDate in
                    Task { _ = await mailStore.snooze(email, until: targetDate) }
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .alert(
                "Couldn’t finish that",
                isPresented: Binding(
                    get: { mailStore.actionError != nil },
                    set: { if !$0 { mailStore.actionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { mailStore.actionError = nil }
            } message: {
                if let error = mailStore.actionError {
                    Text(error)
                }
            }
            .task(id: mailStore.selectedSegment) {
                await mailStore.loadIfNeeded(segment: mailStore.selectedSegment)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        let emails = mailStore.currentEmails
        let phase = mailStore.currentPhase

        if !emails.isEmpty {
            List {
                ForEach(emails) { email in
                    NavigationLink(value: email) {
                        EmailRowView(email: email)
                    }
                    .listRowBackground(CookieColor.page)
                    .listRowSeparatorTint(CookieColor.hairline)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            Task { _ = await mailStore.archive(email) }
                        } label: {
                            Label("Archive", systemImage: "archivebox")
                        }
                        .tint(CookieColor.forest)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            snoozeTarget = email
                        } label: {
                            Label("Snooze", systemImage: "clock")
                        }
                        .tint(CookieColor.switchOn)

                        Button {
                            Task { _ = await mailStore.setUnread(email, isUnread: !email.isUnread) }
                        } label: {
                            Label(
                                email.isUnread ? "Mark read" : "Mark unread",
                                systemImage: email.isUnread ? "envelope.open" : "envelope.badge"
                            )
                        }
                        .tint(CookieColor.secondaryText)
                    }
                    .onAppear {
                        Task { await mailStore.loadMoreIfNeeded(currentEmailID: email.id) }
                    }
                }

                if mailStore.isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView()
                            .accessibilityLabel("Loading more emails")
                        Spacer()
                    }
                    .listRowBackground(CookieColor.page)
                    .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .animation(reduceMotion ? nil : .default, value: emails.map(\.id))
            .refreshable {
                await mailStore.refresh()
            }
            .accessibilityIdentifier("mail-list")
        } else {
            switch phase {
            case .idle, .loading:
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                    Text("Loading \(mailStore.selectedSegment.title.lowercased())…")
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("mail-loading-state")

            case .loaded:
                ScrollView {
                    EmptyInboxView(segment: mailStore.selectedSegment)
                }
                .refreshable {
                    await mailStore.refresh()
                }
                .accessibilityIdentifier("mail-empty-state")

            case .offline:
                ScrollView {
                    ContentUnavailableView {
                        Label("You’re offline", systemImage: "wifi.slash")
                    } description: {
                        Text("Emails you’ve already opened or synced will appear here when offline.")
                    } actions: {
                        Button("Try again") {
                            Task { await mailStore.refresh() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CookieColor.forest)
                        .frame(minHeight: 44)
                    }
                    .padding(.top, 48)
                }
                .refreshable {
                    await mailStore.refresh()
                }
                .accessibilityIdentifier("mail-offline-state")

            case .failed(let message):
                ScrollView {
                    ContentUnavailableView {
                        Label("Couldn’t load mail", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try again") {
                            Task { await mailStore.refresh() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CookieColor.forest)
                        .frame(minHeight: 44)
                    }
                    .padding(.top, 48)
                }
                .refreshable {
                    await mailStore.refresh()
                }
                .accessibilityIdentifier("mail-error-state")
            }
        }
    }

    private var offlineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .foregroundStyle(CookieColor.forest)
            Text("Offline — showing saved mail")
                .font(.footnote.weight(.medium))
                .foregroundStyle(CookieColor.forest)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(reduceTransparency ? CookieColor.cream : CookieColor.sage.opacity(0.75))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Offline. Showing saved mail.")
        .accessibilityIdentifier("mail-offline-banner")
    }
}
