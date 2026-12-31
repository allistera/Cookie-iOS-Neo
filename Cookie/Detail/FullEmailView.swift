import SwiftUI

struct FullEmailView: View {
    @Bindable var detailStore: MessageDetailStore

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var webViewHeight: CGFloat = 240

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(detailStore.email.displaySubject)
                        .font(.title3.bold())
                        .foregroundStyle(CookieColor.forest)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("\(detailStore.email.senderName) · \(detailStore.email.formattedDetailDate())")
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                }

                if detailStore.hasBlockedRemoteImages {
                    remoteImagesBanner
                }

                bodyContent
            }
            .padding(16)
        }
        .background(CookieColor.page.ignoresSafeArea())
        .navigationTitle("Full email")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await detailStore.load()
        }
    }

    private var remoteImagesBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "eye.slash")
                .foregroundStyle(CookieColor.forest)
                .accessibilityHidden(true)
            Text("Remote images are blocked to protect your privacy.")
                .font(.footnote)
                .foregroundStyle(CookieColor.forest)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Load images") {
                detailStore.showRemoteImages()
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(CookieColor.forest)
            .frame(minHeight: 44)
            .accessibilityIdentifier("load-remote-images-button")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            reduceTransparency ? CookieColor.cream : CookieColor.sage.opacity(0.7),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .accessibilityIdentifier("remote-images-blocked-banner")
    }

    @ViewBuilder
    private var bodyContent: some View {
        switch detailStore.bodyPhase {
        case .loading:
            HStack {
                Spacer()
                ProgressView("Loading email…")
                Spacer()
            }
            .padding(.vertical, 48)

        case .offlineUnavailable:
            ContentUnavailableView {
                Label("Offline", systemImage: "wifi.slash")
            } description: {
                Text("This email hasn’t been saved on your iPhone yet. Reconnect to read it.")
            } actions: {
                Button("Try again") {
                    Task { await detailStore.load() }
                }
                .buttonStyle(.borderedProminent)
                .tint(CookieColor.forest)
                .frame(minHeight: 44)
            }
            .padding(.top, 24)

        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn’t load email", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") {
                    Task { await detailStore.load() }
                }
                .buttonStyle(.borderedProminent)
                .tint(CookieColor.forest)
                .frame(minHeight: 44)
            }
            .padding(.top, 24)

        case .loaded(let body, _):
            if let html = body.bodyHtml, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                EmailBodyWebView(
                    html: html,
                    blocksRemoteContent: !detailStore.allowsRemoteImages,
                    measuredHeight: $webViewHeight
                )
                .frame(height: max(webViewHeight, 120))
                .accessibilityIdentifier("full-email-webview")
            } else if let plain = body.bodyText, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(plain)
                    .font(.body)
                    .foregroundStyle(CookieColor.forest)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("full-email-plain-text")
            } else {
                Text("This message has no body content.")
                    .font(.body)
                    .foregroundStyle(CookieColor.secondaryText)
            }
        }
    }
}
