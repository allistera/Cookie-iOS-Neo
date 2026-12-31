import SwiftUI

struct EmptyInboxView: View {
    let segment: MailSegment

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 44)

            if segment == .needsYou {
                Image("EmptyInboxCookie")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 260)
                    .accessibilityLabel("A cookie in a nightcap, asleep in an open envelope")
            } else {
                Image(systemName: segment == .feed ? "newspaper" : "receipt")
                    .font(.system(size: 48))
                    .foregroundStyle(CookieColor.secondaryText)
                    .padding(.bottom, 8)
                    .accessibilityHidden(true)
            }

            Text(segment.emptyTitle)
                .font(.title2.bold())
                .foregroundStyle(CookieColor.forest)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(segment.emptySubtitle)
                .font(.body)
                .foregroundStyle(CookieColor.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)

            Spacer(minLength: 44)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }
}
