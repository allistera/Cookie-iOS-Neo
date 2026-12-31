import SwiftUI

struct EmailRowView: View {
    let email: EmailSummary
    var hasReplyReady: Bool = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(email.isUnread ? CookieColor.switchOn : Color.clear)
                .frame(width: 9, height: 9)
                .padding(.top, 6)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                headerRow

                Text(email.displaySubject)
                    .font(.subheadline.weight(email.isUnread ? .medium : .regular))
                    .foregroundStyle(CookieColor.forest)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)

                if !composedPreview.isEmpty {
                    Text(composedPreview)
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                }
            }
        }
        .frame(minHeight: 44, alignment: .topLeading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("Opens message key points and full email.")
        .accessibilityIdentifier("email-row-\(email.id)")
    }

    private var composedPreview: String {
        let base = email.previewText
        if hasReplyReady {
            return base.isEmpty ? "Reply ready." : "\(base) Reply ready."
        }
        return base
    }

    @ViewBuilder
    private var headerRow: some View {
        let dateText = email.formattedListDate()
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(email.displayName)
                    .font(.headline)
                    .foregroundStyle(CookieColor.forest)
                Text(dateText)
                    .font(.caption)
                    .foregroundStyle(CookieColor.secondaryText)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(email.displayName)
                    .font(.headline)
                    .foregroundStyle(CookieColor.forest)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(dateText)
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if email.isUnread { parts.append("Unread") }
        parts.append(email.displayName)
        parts.append(email.displaySubject)
        if !composedPreview.isEmpty { parts.append(composedPreview) }
        parts.append(email.formattedDetailDate())
        return parts.joined(separator: ". ")
    }
}
