import SwiftUI

struct AutomationsView: View {
    @Bindable var automationsStore: AutomationsStore
    @FocusState private var promptFocused: Bool

    var body: some View {
        NavigationStack {
            content
                .background(CookieColor.page.ignoresSafeArea())
                .navigationTitle("Automations")
                .navigationBarTitleDisplayMode(.large)
                .alert(
                    "Couldn’t finish that",
                    isPresented: Binding(
                        get: { automationsStore.actionError != nil },
                        set: { if !$0 { automationsStore.actionError = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) { automationsStore.actionError = nil }
                } message: {
                    if let error = automationsStore.actionError {
                        Text(error)
                    }
                }
                .task {
                    await automationsStore.loadIfNeeded()
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch automationsStore.phase {
        case .idle, .loading:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Loading automations…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("automations-loading-state")

        case .offline:
            ScrollView {
                ContentUnavailableView {
                    Label("You’re offline", systemImage: "wifi.slash")
                } description: {
                    Text("Reconnect to view or change your automations.")
                } actions: {
                    Button("Try again") {
                        Task { await automationsStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 56)
            }
            .refreshable { await automationsStore.refresh() }
            .accessibilityIdentifier("automations-offline-state")

        case .failed(let message):
            ScrollView {
                ContentUnavailableView {
                    Label("Couldn’t load Automations", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try again") {
                        Task { await automationsStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 56)
            }
            .refreshable { await automationsStore.refresh() }
            .accessibilityIdentifier("automations-error-state")

        case .loaded:
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("\(automationsStore.runningCount) running")
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                        .accessibilityIdentifier("automations-running-count")

                    if automationsStore.automations.isEmpty {
                        ContentUnavailableView {
                            Label("No automations yet", systemImage: "bolt")
                        } description: {
                            Text("Describe a rule below in plain words and Cookie will run it for you.")
                        }
                        .padding(.vertical, 16)
                    } else {
                        automationsListCard
                    }

                    naturalLanguageCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .refreshable { await automationsStore.refresh() }
            .accessibilityIdentifier("automations-scroll-view")
        }
    }

    private var automationsListCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(automationsStore.automations.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Divider()
                        .overlay(CookieColor.hairline)
                        .padding(.leading, 16)
                }

                Toggle(
                    isOn: Binding(
                        get: { item.enabled },
                        set: { newValue in
                            Task { _ = await automationsStore.setEnabled(item, enabled: newValue) }
                        }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(CookieColor.forest)
                            .fixedSize(horizontal: false, vertical: true)

                        if !item.instruction.isEmpty && item.instruction != item.name {
                            Text(item.instruction)
                                .font(.subheadline)
                                .foregroundStyle(CookieColor.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .tint(CookieColor.switchOn)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("automation-toggle-\(item.id)")
            }
        }
        .background(
            CookieColor.card,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .accessibilityIdentifier("automations-list-card")
    }

    private var naturalLanguageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add another in your own words")
                .font(.headline)
                .foregroundStyle(CookieColor.forest)

            HStack(spacing: 8) {
                TextField("When a parcel is on its way…", text: $automationsStore.draftPrompt)
                    .font(.body)
                    .foregroundStyle(CookieColor.forest)
                    .submitLabel(.done)
                    .focused($promptFocused)
                    .onSubmit {
                        Task { _ = await automationsStore.createFromNaturalLanguage() }
                    }
                    .accessibilityIdentifier("automation-prompt-field")

                if automationsStore.isCreating {
                    ProgressView()
                } else if !automationsStore.draftPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Add") {
                        promptFocused = false
                        Task { _ = await automationsStore.createFromNaturalLanguage() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("automation-prompt-add-button")
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(CookieColor.card, in: Capsule())
        }
        .padding(18)
        .background(
            CookieColor.sage,
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .accessibilityIdentifier("automation-add-card")
    }
}
