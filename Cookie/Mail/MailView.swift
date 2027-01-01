import SwiftUI

struct MailView: View {
    @Bindable var mailStore: MailStore
    let todayStore: TodayStore
    let client: any MailNetworking
    let cache: any MailCaching
    let profile: UserProfile
    let onSignOut: () -> Void
    var onOpenToday: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var snoozeTarget: EmailSummary?
    @State private var showComposeSheet = false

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
            .safeAreaInset(edge: .bottom) {
                if let undoable = mailStore.pendingUndoArchive {
                    undoArchiveBanner(for: undoable)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .default, value: mailStore.pendingUndoArchive?.id)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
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

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showComposeSheet = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .accessibilityLabel("New email")
                    }
                    .accessibilityIdentifier("mail-compose-button")
                }
            }
            .navigationDestination(for: EmailSummary.self) { email in
                MessageDetailView(
                    email: email,
                    client: client,
                    cache: cache,
                    mailStore: mailStore,
                    todayStore: todayStore,
                    onOpenToday: onOpenToday
                )
            }
            .sheet(item: $snoozeTarget) { email in
                SnoozeSheet(email: email) { targetDate in
                    Task { _ = await mailStore.snooze(email, until: targetDate) }
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showComposeSheet) {
                ReplySheet(
                    mode: .compose,
                    existingDraft: nil,
                    client: client,
                    mailStore: mailStore
                )
                .presentationDetents([.large])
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
        let segment = mailStore.selectedSegment
        let emails = mailStore.currentEmails
        let phase = mailStore.currentPhase

        if !emails.isEmpty {
            List {
                ForEach(emails) { email in
                    NavigationLink(value: email) {
                        EmailRowView(
                            email: email,
                            hasReplyReady: mailStore.hasReplyReady(for: email.id)
                        )
                    }
                    .listRowBackground(CookieColor.page)
                    .listRowSeparatorTint(CookieColor.hairline)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button {
                            Task {
                                if await mailStore.archive(email) {
                                    todayStore.removeLocallyByMessageID(email.id)
                                    AccessibilityNotification.Announcement(
                                        "Email archived. Undo available."
                                    ).post()
                                }
                            }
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
                        if email.id == emails.last?.id && mailStore.hasMore(for: segment) {
                            Task { await mailStore.loadNextPage(in: segment) }
                        }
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

    private func undoArchiveBanner(for undoable: UndoableArchive) -> some View {
        let bar = HStack(spacing: 12) {
            Text("Archived")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CookieColor.forest)

            Spacer(minLength: 8)

            Button("Undo") {
                Task { _ = await mailStore.undoLastArchive() }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(CookieColor.forest)
            .frame(minHeight: 44)
            .accessibilityLabel("Undo archive of \(undoable.email.displaySubject)")
            .accessibilityIdentifier("undo-archive-button")

            Button {
                mailStore.dismissUndoArchive()
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CookieColor.secondaryText)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Dismiss archived notice")
        }
        .padding(.leading, 18)
        .padding(.trailing, 4)
        .padding(.vertical, 4)

        return Group {
            if reduceTransparency {
                bar
                    .background(CookieColor.card, in: Capsule())
                    .overlay(Capsule().stroke(CookieColor.hairline, lineWidth: 1))
            } else {
                bar
                    .glassEffect(.regular, in: .capsule)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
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
