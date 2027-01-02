import SwiftUI
import UIKit

struct TodayView: View {
    @Bindable var todayStore: TodayStore
    let mailStore: MailStore
    let client: any MailNetworking
    let cache: any MailCaching
    let profile: UserProfile
    let onSignOut: () -> Void

    @State private var notifications = NotificationPermissionManager()
    @State private var copiedCodeID: String?
    @State private var pasteboardClearTask: Task<Void, Never>?
    @State private var showNotificationDeniedAlert = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        NavigationStack {
            content
                .background(CookieColor.page.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Section(profile.email ?? profile.name) {
                                Button {
                                    Task { await todayStore.refresh() }
                                } label: {
                                    Label("Refresh Today", systemImage: "arrow.clockwise")
                                }

                                Button {
                                    Task {
                                        await notifications.refreshStatus()
                                        if notifications.status == .denied {
                                            showNotificationDeniedAlert = true
                                        } else if notifications.status == .notDetermined {
                                            await notifications.requestOnFirstNeed()
                                        }
                                    }
                                } label: {
                                    Label(
                                        notifications.status == .authorized
                                            ? "Notifications on"
                                            : "Enable notifications",
                                        systemImage: notifications.status == .authorized
                                            ? "bell.badge.fill"
                                            : "bell"
                                    )
                                }

                                Button(role: .destructive, action: onSignOut) {
                                    Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                                }
                            }
                        } label: {
                            Image(systemName: "square.grid.2x2")
                                .accessibilityLabel("Cookie menu")
                        }
                        .accessibilityIdentifier("today-menu-button")
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await todayStore.togglePause() }
                        } label: {
                            Image(systemName: todayStore.isPaused ? "play.fill" : "pause")
                                .foregroundStyle(todayStore.isPaused ? CookieColor.switchOn : CookieColor.forest)
                                .accessibilityLabel(todayStore.isPaused ? "Resume inbox" : "Pause inbox")
                        }
                        .accessibilityIdentifier("today-pause-button")
                    }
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
                .alert(
                    "Couldn’t finish that",
                    isPresented: Binding(
                        get: { todayStore.actionError != nil },
                        set: { if !$0 { todayStore.actionError = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) { todayStore.actionError = nil }
                } message: {
                    if let error = todayStore.actionError {
                        Text(error)
                    }
                }
                .alert("Notifications are turned off", isPresented: $showNotificationDeniedAlert) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("You can enable Cookie notifications anytime in Settings.")
                }
                .task {
                    await todayStore.loadIfNeeded()
                    await notifications.refreshStatus()
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch todayStore.phase {
        case .idle, .loading:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Checking your day…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("today-loading-state")

        case .offline:
            ScrollView {
                ContentUnavailableView {
                    Label("You’re offline", systemImage: "wifi.slash")
                } description: {
                    Text("Reconnect to refresh your day’s schedule and attention list.")
                } actions: {
                    Button("Try again") {
                        Task { await todayStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 56)
            }
            .refreshable { await todayStore.refresh() }
            .accessibilityIdentifier("today-offline-state")

        case .failed(let message):
            ScrollView {
                ContentUnavailableView {
                    Label("Couldn’t load Today", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try again") {
                        Task { await todayStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 56)
            }
            .refreshable { await todayStore.refresh() }
            .accessibilityIdentifier("today-error-state")

        case .loaded:
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        VStack(alignment: .leading, spacing: 20) {
                            headerSection(at: context.date)

                            if todayStore.isPaused {
                                pausedBanner
                            }

                            if !todayStore.activeCodes.isEmpty {
                                liveCodesSection
                            }

                            if let next = todayStore.nextEvent(at: context.date) {
                                nextEventCard(next, now: context.date)
                            }
                        }
                    }

                    if !todayStore.attentionItems.isEmpty {
                        attentionCard
                    } else {
                        emptyAttentionCard
                    }

                    if todayStore.shouldShowCatchUp {
                        catchUpRow
                    }

                    Text("Cookie filed the rest of this morning’s mail.")
                        .font(.footnote)
                        .foregroundStyle(CookieColor.secondaryText)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .refreshable {
                await todayStore.refresh()
            }
            .animation(reduceMotion ? nil : .default, value: todayStore.attentionItems.map(\.id))
        }
    }

    private func headerSection(at referenceDate: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(todayStore.dateHeading)
                .font(.subheadline)
                .foregroundStyle(CookieColor.secondaryText)
                .accessibilityIdentifier("today-date-heading")

            Text(todayStore.availabilityHeading(at: referenceDate))
                .font(.largeTitle.bold())
                .foregroundStyle(CookieColor.forest)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today-availability-heading")

            Text(todayStore.attentionHeading)
                .font(.largeTitle.bold())
                .foregroundStyle(CookieColor.switchOn)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("today-attention-heading")
        }
    }

    private var pausedBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(CookieColor.forest)
                .accessibilityHidden(true)
            Text("Inbox is paused. New mail waits until you resume.")
                .font(.subheadline)
                .foregroundStyle(CookieColor.forest)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Resume") {
                Task { await todayStore.togglePause() }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(CookieColor.forest)
            .frame(minHeight: 44)
            .accessibilityIdentifier("today-resume-button")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            reduceTransparency ? CookieColor.cream : CookieColor.sage,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    private var liveCodesSection: some View {
        VStack(spacing: 10) {
            ForEach(todayStore.activeCodes) { code in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(code.code)
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(CookieColor.forest)
                        Text(code.sender ?? code.subject ?? "Verification code")
                            .font(.footnote)
                            .foregroundStyle(CookieColor.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(copiedCodeID == code.id ? "Copied" : "Copy") {
                        copyVerificationCode(code)
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)

                    Button {
                        Task {
                            if await todayStore.dismissCode(code) {
                                await archiveMailLocally(id: code.messageId)
                            }
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CookieColor.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Dismiss verification code")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(CookieColor.sage, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityIdentifier("today-otp-card")
            }
        }
    }

    private func nextEventCard(_ event: CalendarEvent, now: Date) -> some View {
        let countdown = event.countdownText(from: now)
        let startLabel = event.start ?? ""

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    Text(event.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    if !countdown.isEmpty {
                        Text(countdown)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    if !startLabel.isEmpty {
                        Text(startLabel)
                            .font(.title3.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if !countdown.isEmpty {
                            Text(countdown)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    Spacer(minLength: 8)
                    if !startLabel.isEmpty {
                        Text(startLabel)
                            .font(.title3.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(
            CookieColor.heroCard,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next event: \(event.title), \(countdown), at \(startLabel)")
        .accessibilityIdentifier("today-next-event-card")
    }

    private var attentionCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(todayStore.attentionItems.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Divider()
                        .overlay(CookieColor.hairline)
                        .padding(.leading, 56)
                }
                attentionRow(item)
            }
        }
        .background(
            CookieColor.card,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private func attentionRow(_ item: TodayAttentionItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                Task {
                    if await todayStore.complete(item), case .mail(let messageID) = item.sourceKind {
                        await archiveMailLocally(id: messageID)
                    }
                }
            } label: {
                Image(systemName: "circle")
                    .font(.title2)
                    .foregroundStyle(CookieColor.switchOn)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mark \(item.title) done")
            .accessibilityIdentifier("today-complete-\(item.id)")

            Group {
                if let linkedEmail = linkedEmail(for: item) {
                    NavigationLink(value: linkedEmail) {
                        attentionRowText(item)
                    }
                    .buttonStyle(.plain)
                } else {
                    attentionRowText(item)
                }
            }
            .padding(.vertical, 12)
            .padding(.trailing, 16)
        }
        .padding(.leading, 4)
    }

    private func attentionRowText(_ item: TodayAttentionItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title)
                .font(.headline)
                .foregroundStyle(CookieColor.forest)
                .fixedSize(horizontal: false, vertical: true)

            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
            }

            if let dueText = item.dueText {
                Text(dueText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(item.isUrgent ? CookieColor.urgent : CookieColor.forest)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyAttentionCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.title)
                .foregroundStyle(CookieColor.switchOn)
                .accessibilityHidden(true)
            Text("Everything for today is handled.")
                .font(.headline)
                .foregroundStyle(CookieColor.forest)
            Text("New urgent mail and scheduled tasks will show up here automatically.")
                .font(.subheadline)
                .foregroundStyle(CookieColor.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            CookieColor.card,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .accessibilityIdentifier("today-empty-attention-card")
    }

    private var catchUpRow: some View {
        NavigationLink {
            CatchUpView(
                client: client,
                cache: cache,
                mailStore: mailStore,
                todayStore: todayStore
            )
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.body.weight(.medium))
                    .foregroundStyle(CookieColor.forest)
                    .accessibilityHidden(true)

                Text("Catch up on time away")
                    .font(.body.weight(.medium))
                    .foregroundStyle(CookieColor.forest)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CookieColor.secondaryText)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(
                CookieColor.card,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today-catch-up-row")
    }

    private func copyVerificationCode(_ code: LiveOTPCode) {
        UIPasteboard.general.string = code.code
        copiedCodeID = code.id
        pasteboardClearTask?.cancel()
        let copied = code.code
        pasteboardClearTask = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            if UIPasteboard.general.string == copied {
                UIPasteboard.general.items = []
            }
            if copiedCodeID == code.id {
                copiedCodeID = nil
            }
        }
    }

    private func archiveMailLocally(id: String) async {
        mailStore.removeLocally(id: id)
        await cache.updateEmailState(id: id, isUnread: nil, removeFromAllSegments: true)
    }

    private func linkedEmail(for item: TodayAttentionItem) -> EmailSummary? {
        guard let messageID = item.messageID else { return nil }
        for segment in MailSegment.allCases {
            if let existing = mailStore.emails(for: segment).first(where: { $0.id == messageID }) {
                return existing
            }
        }
        let live = todayStore.liveMail.first { $0.id == messageID }
        let task = todayStore.tasks.first { $0.messageId == messageID }
        return EmailSummary(
            id: messageID,
            fromName: live?.fromName,
            fromAddress: live?.fromAddress ?? task?.replyTo ?? "",
            subject: live?.subject ?? task?.messageSubject ?? item.title,
            snippet: item.subtitle,
            sentAt: live?.sentAt ?? .distantPast,
            isUnread: false
        )
    }
}
