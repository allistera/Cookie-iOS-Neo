import SwiftUI

struct MessageDetailView: View {
    @State private var detailStore: MessageDetailStore
    @State private var showSnoozeSheet = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        email: EmailSummary,
        client: any MailNetworking,
        cache: any MailCaching,
        mailStore: MailStore
    ) {
        _detailStore = State(
            initialValue: MessageDetailStore(
                email: email,
                client: client,
                cache: cache,
                onMarkedRead: { id, isUnread in
                    mailStore.applyReadLocally(id: id, isUnread: isUnread)
                },
                onArchivedOrSnoozed: { id in
                    mailStore.removeLocally(id: id)
                }
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(detailStore.email.displaySubject)
                    .font(.largeTitle.bold())
                    .foregroundStyle(CookieColor.forest)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("message-detail-subject")

                senderHeader

                if case .loaded(_, let fromCache) = detailStore.bodyPhase, fromCache {
                    offlineCacheNotice
                }

                keyPointsCard

                if let attachments = detailStore.loadedBody?.attachments, !attachments.isEmpty {
                    attachmentsCard(attachments)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(CookieColor.page.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task {
                        if await detailStore.archive() {
                            dismiss()
                        }
                    }
                } label: {
                    Image(systemName: "archivebox")
                        .accessibilityLabel("Archive email")
                }
                .accessibilityIdentifier("detail-archive-button")

                Menu {
                    Button {
                        showSnoozeSheet = true
                    } label: {
                        Label("Snooze", systemImage: "clock")
                    }

                    Button {
                        Task { await detailStore.toggleReadStatus() }
                    } label: {
                        Label(
                            detailStore.email.isUnread ? "Mark as read" : "Mark as unread",
                            systemImage: detailStore.email.isUnread ? "envelope.open" : "envelope.badge"
                        )
                    }

                    if detailStore.hasBlockedRemoteImages {
                        Button {
                            detailStore.showRemoteImages()
                        } label: {
                            Label("Load remote images", systemImage: "photo")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .accessibilityLabel("More actions")
                }
                .accessibilityIdentifier("detail-more-menu")
            }
        }
        .sheet(isPresented: $showSnoozeSheet) {
            SnoozeSheet(email: detailStore.email) { date in
                Task {
                    if await detailStore.snooze(until: date) {
                        dismiss()
                    }
                }
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .alert(
            "Couldn’t finish that",
            isPresented: Binding(
                get: { detailStore.actionError != nil },
                set: { if !$0 { detailStore.actionError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { detailStore.actionError = nil }
        } message: {
            if let error = detailStore.actionError {
                Text(error)
            }
        }
        .task {
            await detailStore.load()
        }
    }

    private var senderHeader: some View {
        HStack(spacing: 12) {
            Text(detailStore.email.initials)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CookieColor.forest)
                .frame(width: 40, height: 40)
                .background(CookieColor.sage, in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(detailStore.email.senderName)
                    .font(.headline)
                    .foregroundStyle(CookieColor.forest)
                    .fixedSize(horizontal: false, vertical: true)

                Text("To you, \(detailStore.email.formattedDetailDate())")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("From \(detailStore.email.senderName), to you, \(detailStore.email.formattedDetailDate())")
    }

    private var offlineCacheNotice: some View {
        Label("Reading offline copy", systemImage: "wifi.slash")
            .font(.footnote.weight(.medium))
            .foregroundStyle(CookieColor.forest)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                reduceTransparency ? CookieColor.cream : CookieColor.sage.opacity(0.65),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
    }

    private var keyPointsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Key points")
                    .font(.headline)
                    .foregroundStyle(CookieColor.forest)

                switch detailStore.bodyPhase {
                case .loading where detailStore.keyPoints.isEmpty:
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading summary…")
                            .font(.subheadline)
                            .foregroundStyle(CookieColor.secondaryText)
                    }
                    .padding(.vertical, 4)

                case .offlineUnavailable where detailStore.keyPoints.isEmpty:
                    Text("Connect to the internet to load the full message.")
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)

                case .failed(let message) where detailStore.keyPoints.isEmpty:
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(CookieColor.secondaryText)
                        Button("Try again") {
                            Task { await detailStore.load() }
                        }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                    }

                default:
                    if detailStore.keyPoints.isEmpty {
                        Text("No summary available yet. Open the full email to read it.")
                            .font(.subheadline)
                            .foregroundStyle(CookieColor.secondaryText)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(detailStore.keyPoints.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("•")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(CookieColor.forest)
                                        .accessibilityHidden(true)
                                    Text(point)
                                        .font(.body)
                                        .foregroundStyle(CookieColor.forest)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)

            Divider()
                .overlay(CookieColor.hairline)

            NavigationLink {
                FullEmailView(detailStore: detailStore)
            } label: {
                HStack {
                    Text("Read the full email")
                        .font(.body)
                        .foregroundStyle(CookieColor.forest)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CookieColor.secondaryText)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("read-full-email-button")
        }
        .background(
            CookieColor.cream,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private func attachmentsCard(_ attachments: [MessageAttachment]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Attachments")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CookieColor.secondaryText)

            ForEach(attachments) { attachment in
                HStack(spacing: 10) {
                    Image(systemName: "paperclip")
                        .foregroundStyle(CookieColor.forest)
                    Text(attachment.filename)
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.forest)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.vertical, 6)
            }
        }
        .padding(16)
        .background(
            CookieColor.card,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }
}
