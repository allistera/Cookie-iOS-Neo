import SwiftUI

struct SignInView: View {
    let isSigningIn: Bool
    let notice: String?
    let onSignIn: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 48)

                Image("EmptyInboxCookie")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220)
                    .accessibilityHidden(true)

                VStack(spacing: 10) {
                    Text("Cookie")
                        .font(.largeTitle.bold())
                        .foregroundStyle(CookieColor.forest)

                    Text("Calm email that puts what needs you first and files the rest quietly.")
                        .font(.body)
                        .foregroundStyle(CookieColor.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)

                if let notice, !notice.isEmpty {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(CookieColor.urgent)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .accessibilityLabel(notice)
                }

                Button(action: onSignIn) {
                    Group {
                        if isSigningIn {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(.white)
                                Text("Signing in…")
                            }
                        } else {
                            Text("Sign in")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(CookieColor.forest)
                .disabled(isSigningIn)
                .accessibilityIdentifier("sign-in-button")
                .padding(.top, 8)

                Spacer(minLength: 32)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
        .background(CookieColor.page.ignoresSafeArea())
    }
}
