import SwiftUI

struct DocumentsView: View {
    @Bindable var documentsStore: DocumentsStore
    @State private var showAddSheet: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(documentsStore: DocumentsStore, presentAddSheetInitially: Bool = false) {
        self.documentsStore = documentsStore
        _showAddSheet = State(initialValue: presentAddSheetInitially)
    }

    var body: some View {
        content
            .background(CookieColor.page.ignoresSafeArea())
            .navigationTitle("Documents")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .accessibilityLabel("Add a document")
                    }
                    .accessibilityIdentifier("documents-add-button")
                }
            }
            .sheet(isPresented: $showAddSheet) {
                AddDocumentSheet(documentsStore: documentsStore)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .alert(
                "Couldn’t finish that",
                isPresented: Binding(
                    get: { documentsStore.actionError != nil },
                    set: { if !$0 { documentsStore.actionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { documentsStore.actionError = nil }
            } message: {
                if let error = documentsStore.actionError {
                    Text(error)
                }
            }
            .task {
                await documentsStore.loadIfNeeded()
            }
    }

    @ViewBuilder
    private var content: some View {
        switch documentsStore.phase {
        case .idle, .loading:
            VStack(spacing: 12) {
                Spacer()
                ProgressView()
                Text("Loading documents…")
                    .font(.subheadline)
                    .foregroundStyle(CookieColor.secondaryText)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("documents-loading-state")

        case .offline:
            ScrollView {
                ContentUnavailableView {
                    Label("You’re offline", systemImage: "wifi.slash")
                } description: {
                    Text("Reconnect to view or add documents.")
                } actions: {
                    Button("Try again") {
                        Task { await documentsStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 56)
            }
            .refreshable { await documentsStore.refresh() }
            .accessibilityIdentifier("documents-offline-state")

        case .failed(let message):
            ScrollView {
                ContentUnavailableView {
                    Label("Couldn’t load Documents", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try again") {
                        Task { await documentsStore.refresh() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CookieColor.forest)
                    .frame(minHeight: 44)
                }
                .padding(.top, 56)
            }
            .refreshable { await documentsStore.refresh() }
            .accessibilityIdentifier("documents-error-state")

        case .loaded:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(
                        documentsStore.listComplete
                            ? "\(documentsStore.rows.count) saved"
                            : "\(documentsStore.rows.count) saved, more available"
                    )
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                        .accessibilityIdentifier("documents-saved-count")

                    if documentsStore.rows.isEmpty {
                        ContentUnavailableView {
                            Label("No documents saved", systemImage: "doc")
                        } description: {
                            Text("Scan a document, pick a file, or save a link to keep it organised here.")
                        } actions: {
                            Button("Add a document") {
                                showAddSheet = true
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(CookieColor.forest)
                            .frame(minHeight: 44)
                        }
                        .padding(.top, 24)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(documentsStore.rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 {
                                    Divider()
                                        .overlay(CookieColor.hairline)
                                        .padding(.leading, 16)
                                }
                                documentRow(row)
                            }
                        }
                        .background(
                            CookieColor.card,
                            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .refreshable { await documentsStore.refresh() }
        }
    }

    private func documentRow(_ row: UnifiedDocumentRow) -> some View {
        let dateText = row.formattedDate()
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(CookieColor.forest)
                    Text(row.metadataLine)
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                    Text(dateText)
                        .font(.caption)
                        .foregroundStyle(CookieColor.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(CookieColor.forest)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(row.metadataLine)
                            .font(.subheadline)
                            .foregroundStyle(CookieColor.secondaryText)
                    }
                    Spacer(minLength: 8)
                    Text(dateText)
                        .font(.subheadline)
                        .foregroundStyle(CookieColor.secondaryText)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 56)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(row.metadataLine), \(dateText)")
    }
}
