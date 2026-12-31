import SwiftUI

struct SnoozeSheet: View {
    let email: EmailSummary
    let onSelectDate: (Date) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(SnoozePreset.allCases) { preset in
                        let target = preset.targetDate()
                        Button {
                            onSelectDate(target)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: preset.systemImage)
                                    .foregroundStyle(CookieColor.forest)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(CookieColor.forest)
                                    Text(target.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(CookieColor.secondaryText)
                                }
                                Spacer()
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityLabel("\(preset.title), \(target.formatted(date: .abbreviated, time: .shortened))")
                    }
                } header: {
                    Text(email.displaySubject)
                        .lineLimit(2)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(CookieColor.page.ignoresSafeArea())
            .navigationTitle("Snooze")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .accessibilityLabel("Close snooze sheet")
                    }
                }
            }
        }
    }
}
