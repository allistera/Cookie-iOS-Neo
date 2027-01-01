import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct AddDocumentSheet: View {
    @Bindable var documentsStore: DocumentsStore

    @State private var readingFile = false
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var showLinkAlert = false
    @State private var linkURLText = ""
    @State private var linkTitleText = ""
    @State private var cameraNotice: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VStack(spacing: 0) {
                    actionRow(
                        title: "Scan with camera",
                        systemImage: "doc.viewfinder",
                        identifier: "add-doc-scan-button"
                    ) {
                        Task { await handleScanTap() }
                    }

                    Divider()
                        .overlay(CookieColor.hairline)
                        .padding(.leading, 52)

                    actionRow(
                        title: "Choose a file",
                        systemImage: "doc",
                        identifier: "add-doc-file-button"
                    ) {
                        showFileImporter = true
                    }

                    Divider()
                        .overlay(CookieColor.hairline)
                        .padding(.leading, 52)

                    actionRow(
                        title: "Paste a link",
                        systemImage: "link",
                        identifier: "add-doc-link-button"
                    ) {
                        cameraNotice = nil
                        if linkURLText.isEmpty { prefillClipboardLinkIfDetected() }
                        showLinkAlert = true
                    }
                }
                .background(
                    CookieColor.card,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )

                keepInRow

                if readingFile || documentsStore.isUploading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Saving…")
                            .font(.subheadline)
                            .foregroundStyle(CookieColor.secondaryText)
                    }
                    .padding(.top, 4)
                }

                if let cameraNotice = cameraNotice ?? documentsStore.actionError {
                    Text(cameraNotice)
                        .font(.footnote)
                        .foregroundStyle(CookieColor.urgent)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .background(CookieColor.page.ignoresSafeArea())
            .disabled(readingFile || documentsStore.isUploading)
            .interactiveDismissDisabled(readingFile || documentsStore.isUploading)
            .navigationTitle("Add a document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .accessibilityLabel("Close add document sheet")
                    }
                    .accessibilityIdentifier("add-doc-close-button")
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentCameraScanner(
                    onScannedPDF: { data, filename in
                        showScanner = false
                        Task {
                            if await documentsStore.uploadFile(
                                data: data,
                                filename: filename,
                                mimeType: "application/pdf"
                            ) {
                                dismiss()
                            }
                        }
                    },
                    onCancel: {
                        showScanner = false
                    },
                    onFailure: { message in
                        showScanner = false
                        cameraNotice = message
                    }
                )
                .ignoresSafeArea()
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf, .plainText, .image, .data],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
            .alert("Paste a link", isPresented: $showLinkAlert) {
                TextField("https://example.com", text: $linkURLText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                TextField("Title (optional)", text: $linkTitleText)
                Button("Save") {
                    Task {
                        if await documentsStore.saveLink(rawURL: linkURLText, title: linkTitleText) {
                            dismiss()
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func actionRow(
        title: String,
        systemImage: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(CookieColor.forest)
                    .frame(width: 24)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.body)
                    .foregroundStyle(CookieColor.forest)

                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(readingFile || documentsStore.isUploading)
        .accessibilityIdentifier(identifier)
    }

    private var keepInRow: some View {
        HStack {
            Text("Keep in")
                .font(.body)
                .foregroundStyle(CookieColor.forest)

            Spacer()

            Menu {
                ForEach(documentsStore.folders) { folder in
                    Button {
                        documentsStore.selectedFolderID = folder.id
                        Task { await documentsStore.loadFiles(in: folder.id) }
                    } label: {
                        if folder.id == documentsStore.selectedFolderID {
                            Label(folder.title, systemImage: "checkmark")
                        } else {
                            Text(folder.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(documentsStore.selectedFolderName)
                        .font(.body.weight(.medium))
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(CookieColor.switchOn)
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Keep in \(documentsStore.selectedFolderName)")
            .accessibilityIdentifier("add-doc-folder-menu")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(
            CookieColor.card,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    private func handleScanTap() async {
        cameraNotice = nil
        let outcome = await CameraPermissionGate.requestOnFirstNeed()
        switch outcome {
        case .authorized:
            showScanner = true
        case .denied:
            cameraNotice = "Camera access is turned off. Enable it in Settings to scan documents."
        case .unavailable:
            cameraNotice = "Document scanning requires an iPhone camera."
        }
    }

    private func prefillClipboardLinkIfDetected() {
        // Check `hasURLs` without reading clipboard bytes so iOS doesn't show a
        // paste prompt when the clipboard holds non-URL text.
        guard UIPasteboard.general.hasURLs,
            let candidate = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
            let url = URL(string: candidate),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else { return }
        linkURLText = candidate
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        cameraNotice = nil
        let session = documentsStore.sessionID
        readingFile = true
        Task {
            defer { readingFile = false }
            do {
                let data = try await DocumentImport.read(url)
                guard documentsStore.sessionID == session else { return }
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                if await documentsStore.uploadFile(data: data, filename: url.lastPathComponent, mimeType: mime) {
                    dismiss()
                }
            } catch let error as DocumentImport.Failure {
                cameraNotice = error.localizedDescription
            } catch {
                cameraNotice = "Couldn’t read the selected file."
            }
        }
    }
}
