import SwiftUI

struct CatchUpView: View {
    @State private var catchUpStore: CatchUpStore

    private let client: any MailNetworking
    private let cache: any MailCaching
    private let mailStore: MailStore
    private let todayStore: TodayStore

    init(
        client: any MailNetworking,
        cache: any MailCaching,
        mailStore: MailStore,
        todayStore: TodayStore
    ) {
        self.client = client
        self.cache = cache
        self.mailStore = mailStore
        self.todayStore = todayStore
        _catchUpStore = State(initialValue: CatchUpStore(client: client))
    }

    var body: some View {
        content
            .background(CookieColor.page.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(CatchUpRangeOption.allCases) { option in
                            Button {
                                catchUpStore.selectedRange = option
                                Task { await catchUpStore.load(openAttentionItems: todayStore.attentionItems) }
                            } label: {
                                if option == catchUpStore.selectedRange {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(catchUpStore.selectedRange.title)
                                .font(.subheadline.weight(.medium))
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(CookieColor.forest)
                        .accessibilityLabel("Change catch up window, currently \(catchUpStore.selectedRange.title)")
                    }
                    .accessibilityIdentifier("catch-up-range-menu")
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
            .task {
                todayStore.markCaughtUp()
                await catchUpStore.load(openAttentionItems: todayStore.attentionItems)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch catchUpStore.phase {
        case .idle, .loading:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Gathering what happened…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("catch-up-loading-state")

        case .offline:
            ContentUnavailableView {
                Label("You’re offline", systemImage: "wifi.slash")
            } description: {
                Text("Reconnect to build your catch-up briefing.")
            } actions: {
                Button("Try again") {
                    Task { await catchUpStore.load(openAttentionItems: todayStore.attentionItems) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CookieColor.forest)
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("catch-up-offline-state")

        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn’t load Catch up", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") {
                    Task { await catchUpStore.load(openAttentionItems: todayStore.attentionItems) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CookieColor.forest)
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("catch-up-error-state")

        case .loaded(let report):
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("While you were away.")
                            .font(.largeTitle.bold())
                            .foregroundStyle(CookieColor.forest)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("catch-up-heading")

                        Text(actionCountHeading(report.actionItems.count))
                            .font(.largeTitle.bold())
                            .foregroundStyle(CookieColor.switchOn)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(report.rangeSubtitle)
                            .font(.subheadline)
                            .foregroundStyle(CookieColor.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }

                    if report.isEmpty {
                        ContentUnavailableView {
                            Label("All quiet while you were away", systemImage: "checkmark.circle")
                        } description: {
                            Text("Nothing piled up during this window.")
                        }
                        .padding(.top, 24)
                    } else {
                        if !report.actionItems.isEmpty {
                            groupedCard(
                                rows: report.actionItems,
                                background: CookieColor.sage,
                                identifier: "catch-up-actions-card"
                            )
                        }

                        if !report.decisionsMade.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Decisions made")
                                    .font(.title3.bold())
                                    .foregroundStyle(CookieColor.forest)
                                groupedCard(
                                    rows: report.decisionsMade,
                                    background: CookieColor.card,
                                    identifier: "catch-up-decisions-card"
                                )
                            }
                        }

                        if !report.meetingsChanged.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Meetings changed")
                                    .font(.title3.bold())
                                    .foregroundStyle(CookieColor.forest)
                                groupedCard(
                                    rows: report.meetingsChanged,
                                    background: CookieColor.card,
                                    identifier: "catch-up-meetings-card"
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .refreshable {
                await catchUpStore.load(openAttentionItems: todayStore.attentionItems)
            }
            .accessibilityIdentifier("catch-up-scroll-view")
        }
    }

    private func groupedCard(rows: [CatchUpRow], background: Color, identifier: String) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider()
                        .overlay(CookieColor.hairline)
                        .padding(.leading, 16)
                }
                if let email = linkedEmail(for: row) {
                    NavigationLink(value: email) {
                        rowContent(row, showChevron: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    rowContent(row, showChevron: false)
                }
            }
        }
        .background(background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier(identifier)
    }

    private func rowContent(_ row: CatchUpRow, showChevron: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(CookieColor.forest)
                    .fixedSize(horizontal: false, vertical: true)
                if !row.subtitle.isEmpty {
                    Text(row.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CookieColor.secondaryText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func actionCountHeading(_ count: Int) -> String {
        switch count {
        case 0: "Nothing needs you."
        case 1: "One thing needs you."
        case 2: "Two things need you."
        case 3: "Three things need you."
        default: "\(count) things need you."
        }
    }

    private func linkedEmail(for row: CatchUpRow) -> EmailSummary? {
        guard let messageID = row.messageID else { return nil }
        for segment in MailSegment.allCases {
            if let existing = mailStore.emails(for: segment).first(where: { $0.id == messageID }) {
                return existing
            }
        }
        return EmailSummary(
            id: messageID,
            fromName: row.sender?.name,
            fromAddress: row.sender?.address ?? "",
            subject: row.title,
            snippet: row.subtitle,
            sentAt: row.sentAt ?? .distantPast,
            isUnread: false
        )
    }
}
