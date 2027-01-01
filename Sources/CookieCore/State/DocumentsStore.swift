import Foundation
import Observation

@MainActor
@Observable
public final class DocumentsStore {
    public enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case offline
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var folders: [DocumentFolder] = []
    public private(set) var files: [SavedFile] = []
    public private(set) var documents: [DocumentSummary] = []
    public var selectedFolderID: String?
    public private(set) var isUploading = false
    public var actionError: String?
    public private(set) var documentsComplete = true
    public private(set) var filesComplete = true

    public var listComplete: Bool { documentsComplete && filesComplete }

    private struct PendingLink: Hashable {
        let url: String
        let title: String
        let folder: String?
    }
    private var pendingLinks: [PendingLink: DocumentSummary] = [:]
    private(set) var sessionID = UUID()
    private var refreshID = UUID()
    private let client: any MailNetworking

    public init(client: any MailNetworking) {
        self.client = client
    }

    public var selectedFolderName: String {
        if let selectedFolderID,
            let folder = folders.first(where: { $0.id == selectedFolderID })
        {
            return folder.title
        }
        return folders.first?.title ?? "Unfiled"
    }

    public var rows: [UnifiedDocumentRow] {
        let folderNameByID = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.title) })
        var unified: [UnifiedDocumentRow] = []

        for file in files {
            unified.append(
                UnifiedDocumentRow(
                    id: "file:\(file.id)",
                    title: file.displayTitle,
                    kindLabel: file.kindLabel,
                    folderName: file.folderId.flatMap { folderNameByID[$0] },
                    date: file.updatedAt ?? file.createdAt ?? .distantPast
                )
            )
        }

        for doc in documents {
            unified.append(
                UnifiedDocumentRow(
                    id: "doc:\(doc.id)",
                    title: doc.title,
                    kindLabel: "Document",
                    folderName: doc.folderId.flatMap { folderNameByID[$0] },
                    date: doc.updatedAt ?? doc.createdAt ?? .distantPast
                )
            )
        }

        return unified.sorted { $0.date > $1.date }
    }

    public func loadIfNeeded() async {
        if phase == .idle {
            await refresh()
        }
    }

    private static let maxDocumentPages = 10

    private func fetchFiles(folder: String) async throws -> FilesListResponse {
        try await client.get(CookieAPIEndpoints.files(folder: folder))
    }

    private func loadDocumentPages(request: UUID) async throws -> (documents: [DocumentSummary], complete: Bool) {
        var loaded: [DocumentSummary] = []
        var cursor: String?
        var pages = 0
        repeat {
            try Task.checkCancellation()
            guard refreshID == request else { throw CancellationError() }
            let page: DocumentsPageResponse = try await client.get(
                CookieAPIEndpoints.documentsPage(before: cursor)
            )
            loaded.append(contentsOf: page.documents)
            cursor = page.nextCursor
            pages += 1
        } while cursor != nil && pages < Self.maxDocumentPages
        return (loaded, cursor == nil)
    }

    private func mergeFiles(_ incoming: [SavedFile]) {
        var seen = Set(files.map(\.id))
        for file in incoming where seen.insert(file.id).inserted {
            files.append(file)
        }
    }

    /// Loads one folder's files when the UI needs that folder. Pass `nil` for root.
    public func loadFiles(in folderID: String?) async {
        let folder = folderID ?? "root"
        do {
            let response = try await fetchFiles(folder: folder)
            mergeFiles(response.files)
            if !response.isComplete {
                filesComplete = false
            }
        } catch let error as APIError {
            actionError = error.userMessage
        } catch {
            actionError = APIError.transport.userMessage
        }
    }

    public func refresh() async {
        let request = UUID()
        refreshID = request
        if phase == .idle {
            phase = .loading
        }

        do {
            let meta: DocumentsMetaResponse = try await client.get(CookieAPIEndpoints.documentsMeta)
            try Task.checkCancellation()
            guard request == refreshID else { return }

            let loadedDocuments: [DocumentSummary]
            let loadedDocumentsComplete: Bool
            if meta.unchanged {
                loadedDocuments = documents
                loadedDocumentsComplete = documentsComplete
            } else if let embedded = meta.documents {
                loadedDocuments = embedded
                loadedDocumentsComplete = true
            } else {
                let pages = try await loadDocumentPages(request: request)
                loadedDocuments = pages.documents
                loadedDocumentsComplete = pages.complete
            }

            let nextFolders = meta.folders
            let nextSelected: String?
            if nextFolders.contains(where: { $0.id == selectedFolderID }) {
                nextSelected = selectedFolderID
            } else {
                nextSelected = nextFolders.first?.id
            }

            async let rootFilesTask = fetchFiles(folder: "root")
            let selectedFiles: FilesListResponse
            if let nextSelected {
                async let selectedFilesTask = fetchFiles(folder: nextSelected)
                let (rootFiles, folderFiles) = try await (rootFilesTask, selectedFilesTask)
                selectedFiles = folderFiles
                try Task.checkCancellation()
                guard request == refreshID else { return }
                folders = nextFolders
                documents = loadedDocuments
                documentsComplete = loadedDocumentsComplete
                selectedFolderID = nextSelected
                var seen: Set<String> = []
                files = (rootFiles.files + selectedFiles.files).filter { seen.insert($0.id).inserted }
                filesComplete = rootFiles.isComplete && selectedFiles.isComplete
            } else {
                let rootFiles = try await rootFilesTask
                try Task.checkCancellation()
                guard request == refreshID else { return }
                folders = nextFolders
                documents = loadedDocuments
                documentsComplete = loadedDocumentsComplete
                selectedFolderID = nextSelected
                files = rootFiles.files
                filesComplete = rootFiles.isComplete
            }
            phase = .loaded
        } catch is CancellationError {
            guard request == refreshID else { return }
            if phase == .loading { phase = .idle }
            return
        } catch let error as APIError where error.isOffline {
            guard request == refreshID else { return }
            if rows.isEmpty {
                phase = .offline
            } else {
                phase = .loaded
            }
        } catch let error as APIError {
            guard request == refreshID else { return }
            if rows.isEmpty {
                phase = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phase = .loaded
            }
        } catch {
            guard request == refreshID else { return }
            if rows.isEmpty {
                phase = .failed(APIError.transport.userMessage)
            } else {
                actionError = APIError.transport.userMessage
                phase = .loaded
            }
        }
    }

    public func uploadFile(
        data: Data,
        filename: String,
        mimeType: String
    ) async -> Bool {
        guard !isUploading else { return false }
        guard !data.isEmpty, data.count <= DocumentImport.maxFileBytes else {
            actionError = "Choose a non-empty file up to 25 MiB."
            return false
        }
        let session = sessionID
        actionError = nil
        isUploading = true
        defer { if sessionID == session { isUploading = false } }

        var fields: [String: String] = [:]
        if let selectedFolderID {
            fields["folder"] = selectedFolderID
        }

        do {
            let response: FileUploadResponse = try await client.uploadMultipart(
                CookieAPIEndpoints.files,
                fileData: data,
                filename: filename,
                mimeType: mimeType,
                extraFields: fields
            )
            guard sessionID == session else { return false }
            files.removeAll { $0.id == response.file.id }
            files.insert(response.file, at: 0)
            return true
        } catch let error as APIError {
            guard session == sessionID else { return false }
            actionError = error.userMessage
            return false
        } catch {
            guard session == sessionID else { return false }
            actionError = "Couldn’t upload that file. Try again."
            return false
        }
    }

    public func saveLink(rawURL: String, title: String? = nil) async -> Bool {
        guard !isUploading else { return false }
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed),
            let scheme = parsed.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = parsed.host, !host.isEmpty
        else {
            actionError = "Enter a valid web link starting with http:// or https://."
            return false
        }

        let resolvedTitle =
            (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? host

        let session = sessionID
        actionError = nil
        isUploading = true
        defer { if sessionID == session { isUploading = false } }

        let link = PendingLink(url: parsed.absoluteString, title: resolvedTitle, folder: selectedFolderID)
        do {
            // POST creates an empty document. Keep its ID and version for a retry if PATCH fails.
            let document: DocumentSummary
            if let existing = pendingLinks[link] {
                document = existing
            } else {
                let created: DocumentSingleResponse = try await client.post(
                    CookieAPIEndpoints.documents,
                    body: CreateDocumentLinkRequest(title: link.title, folderId: link.folder),
                    encoder: .cookieCamelCase(),
                    decoder: .cookieAPI()
                )
                guard sessionID == session else { return false }
                document = created.document
                pendingLinks[link] = document
            }
            let response: DocumentSingleResponse = try await client.patch(
                CookieAPIEndpoints.documents,
                body: UpdateDocumentLinkRequest(document: document, url: link.url),
                encoder: .cookieCamelCase(),
                decoder: .cookieAPI()
            )
            guard sessionID == session else { return false }
            pendingLinks.removeValue(forKey: link)
            documents.removeAll { $0.id == response.document.id }
            documents.insert(response.document, at: 0)
            return true
        } catch let error as APIError {
            guard session == sessionID else { return false }
            actionError = error.userMessage
            return false
        } catch {
            guard session == sessionID else { return false }
            actionError = "Couldn’t save that link. Try again."
            return false
        }
    }

    public func resetForSignOut() {
        sessionID = UUID()
        refreshID = UUID()
        phase = .idle
        pendingLinks.removeAll()
        folders = []
        files = []
        documents = []
        selectedFolderID = nil
        isUploading = false
        actionError = nil
        documentsComplete = true
        filesComplete = true
    }
}

enum DocumentImport {
    static let maxFileBytes = 25 * 1024 * 1024

    enum Failure: LocalizedError {
        case tooLarge
        case unreadable

        var errorDescription: String? {
            switch self {
            case .tooLarge: "Choose a file or scan up to 25 MiB."
            case .unreadable: "Couldn’t read the selected file or scan."
            }
        }
    }

    @concurrent
    static func read(_ url: URL) async throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard (size ?? 0) <= maxFileBytes else { throw Failure.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        // Bound reads even when the provider reports a stale size.
        var data = Data(capacity: size ?? 0)
        while let chunk = try file.read(upToCount: min(512 * 1024, maxFileBytes + 1 - data.count)), !chunk.isEmpty {
            try Task.checkCancellation()
            guard data.count + chunk.count <= maxFileBytes else { throw Failure.tooLarge }
            data.append(chunk)
        }
        guard !data.isEmpty else { throw Failure.unreadable }
        return data
    }
}
