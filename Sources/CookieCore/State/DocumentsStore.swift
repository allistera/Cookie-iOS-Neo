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

    // The unqualified /files endpoint only returns the root folder.
    private func folderFiles(_ folders: [DocumentFolder], request: UUID) async throws -> [SavedFile] {
        var result: [SavedFile] = []
        let client = self.client
        for start in stride(from: 0, to: folders.count, by: 4) {
            try Task.checkCancellation()
            guard refreshID == request else { throw CancellationError() }
            try await withThrowingTaskGroup(of: [SavedFile].self) { group in
                for folder in folders[start...].prefix(4) {
                    group.addTask {
                        var endpoint = CookieAPIEndpoints.files
                        endpoint.queryItems = [URLQueryItem(name: "folder", value: folder.id)]
                        let response: FilesListResponse = try await client.get(endpoint)
                        return response.files
                    }
                }
                for try await files in group { result.append(contentsOf: files) }
            }
        }
        return result
    }

    public func refresh() async {
        let request = UUID()
        refreshID = request
        if phase == .idle {
            phase = .loading
        }

        do {
            async let workspaceTask: DocumentsWorkspaceResponse = client.get(CookieAPIEndpoints.documents)
            async let filesTask: FilesListResponse = client.get(CookieAPIEndpoints.files)

            let (workspace, filesResponse) = try await (workspaceTask, filesTask)
            let nested = try await folderFiles(workspace.folders, request: request)
            try Task.checkCancellation()
            guard request == refreshID else { return }
            folders = workspace.folders
            documents = workspace.documents
            var seen: Set<String> = []
            files = (filesResponse.files + nested).filter { seen.insert($0.id).inserted }
            if !folders.contains(where: { $0.id == selectedFolderID }) {
                selectedFolderID = folders.first?.id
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
