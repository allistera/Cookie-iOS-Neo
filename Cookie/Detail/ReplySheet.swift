import SwiftUI

struct ReplySheet: View {
    @State private var composer: ReplyComposerStore
    @State private var showDiscardConfirmation = false
    @FocusState private var focusedField: Field?

    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable {
        case to
        case subject
        case body
    }

    init(
        mode: ReplyComposerStore.Mode,
        existingDraft: DraftSummary? = nil,
        client: any MailNetworking,
        mailStore: MailStore
    ) {
        let session = mailStore.sessionID
        _composer = State(
            initialValue: ReplyComposerStore(
                mode: mode,
                existingDraft: existingDraft,
                client: client,
                isCurrentSession: { mailStore.sessionID == session },
                onDraftSaved: { draft in
                    mailStore.setReplyDraftLocally(draft)
                },
                onDraftDeleted: { messageID in
                    if let messageID {
                        mailStore.removeReplyDraftLocally(messageID: messageID)
                    }
                },
                onSent: { messageID in
                    if let messageID {
                        mailStore.removeReplyDraftLocally(messageID: messageID)
                    }
                }
            )
        )
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                recipientRow
                if !composer.cc.isEmpty { metadata("Cc", composer.cc) }
                if !composer.bcc.isEmpty { metadata("Bcc", composer.bcc) }
                if !composer.attachments.isEmpty {
                    metadata("Attachments", composer.attachments.map(\.filename).joined(separator: ", "))
                }
                if let followUpAt = composer.followUpAt { metadata("Follow up", followUpAt) }
                Divider().overlay(CookieColor.hairline)

                subjectRow
                Divider().overlay(CookieColor.hairline)

                statusHeader

                editorContent
            }
            .disabled(!composer.canEdit && composer.loadState == .ready && !composer.isReadOnly)
            .background(CookieColor.page.ignoresSafeArea())
            .navigationTitle(composer.navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        handleCloseTap()
                    } label: {
                        Image(systemName: "xmark")
                            .accessibilityLabel("Close \(composer.navigationTitle.lowercased())")
                    }
                    .disabled(isBusy)
                    .accessibilityIdentifier("reply-close-button")
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task {
                            if await composer.send() {
                                dismiss()
                            }
                        }
                    } label: {
                        if composer.sendState == .sending {
                            ProgressView()
                                .tint(.white)
                                .accessibilityLabel("Sending email")
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.body.weight(.semibold))
                                .accessibilityLabel(composer.isReply ? "Send reply" : "Send email")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .tint(CookieColor.forest)
                    .disabled(!composer.canSend)
                    .accessibilityIdentifier("reply-send-button")
                }
            }
            .interactiveDismissDisabled(composer.hasUnsavedContent || isBusy)
            .confirmationDialog(
                "Keep this draft?",
                isPresented: $showDiscardConfirmation,
                titleVisibility: .visible
            ) {
                Button("Save draft") {
                    Task {
                        if await composer.saveDraftNow() { dismiss() }
                    }
                }
                Button("Discard draft", role: .destructive) {
                    Task {
                        if await composer.discardDraft() { dismiss() }
                    }
                }
                Button("Keep editing", role: .cancel) {}
            }
            .task {
                await composer.loadExistingDraftIfNeeded()
                if composer.isReply && composer.loadState == .ready {
                    focusedField = .body
                } else if !composer.isReply {
                    focusedField = .to
                }
            }
            .onChange(of: composer.bodyText) { _, _ in
                composer.scheduleAutosave()
            }
            .onChange(of: composer.subject) { _, _ in
                composer.scheduleAutosave()
            }
            .onChange(of: composer.to) { _, _ in
                composer.scheduleAutosave()
            }
        }
    }

    private var isBusy: Bool {
        composer.isSavingDraft || composer.isDiscarding || composer.sendState == .sending
            || composer.sendState == .sent || composer.loadState == .generatingAI
    }

    private func metadata(_ label: String, _ value: String) -> some View {
        Text("\(label): \(value)")
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
    }

    private var recipientRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("To")
                .foregroundStyle(CookieColor.secondaryText)
            TextField("Recipient email", text: $composer.to, axis: .vertical)
                .foregroundStyle(CookieColor.forest)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .to)
                .disabled(!composer.canEdit)
                .accessibilityIdentifier("reply-to-field")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
    }

    private var subjectRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Subject")
                .font(.body)
                .foregroundStyle(CookieColor.secondaryText)

            TextField("Subject", text: $composer.subject)
                .font(.body)
                .foregroundStyle(CookieColor.forest)
                .focused($focusedField, equals: .subject)
                .disabled(!composer.canEdit)
                .accessibilityIdentifier("reply-subject-field")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
    }

    @ViewBuilder
    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            if composer.isReadOnly {
                Text("This draft contains formatting. Edit or send it in Cookie on the web to keep the original.")
                    .font(.subheadline)
            } else if composer.isAIGenerated {
                Text("Cookie wrote this. Check it before you send.")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reply-ai-notice")
            } else if composer.isReply && composer.loadState == .ready {
                Button {
                    Task { await composer.generateAIDraft() }
                } label: {
                    Label("Draft with Cookie", systemImage: "sparkles")
                        .font(.subheadline.weight(.medium))
                }
                .tint(CookieColor.forest)
                .frame(minHeight: 44)
                .disabled(composer.isSavingDraft)
                .accessibilityIdentifier("reply-draft-with-cookie-button")
            }

            if let errorMessage = composer.errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(CookieColor.urgent)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reply-error-message")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    @ViewBuilder
    private var editorContent: some View {
        switch composer.loadState {
        case .loadingDraft:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Loading draft…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("reply-loading-state")

        case .generatingAI:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Drafting a reply…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("reply-generating-state")

        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn’t load draft", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") {
                    Task { await composer.loadExistingDraftIfNeeded() }
                }
                .buttonStyle(.borderedProminent)
                .tint(CookieColor.forest)
                .frame(minHeight: 44)
            }

        case .ready:
            TextEditor(text: $composer.bodyText)
                .disabled(!composer.canEdit)
                .font(.body)
                .foregroundStyle(CookieColor.forest)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .focused($focusedField, equals: .body)
                .accessibilityLabel("Message body")
                .accessibilityIdentifier("reply-body-editor")
        }
    }

    private func handleCloseTap() {
        if composer.hasUnsavedContent {
            showDiscardConfirmation = true
        } else {
            dismiss()
        }
    }
}
