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

    public func refresh() async {
        if phase == .idle {
            phase = .loading
        }

        do {
            async let workspaceTask: DocumentsWorkspaceResponse = client.get(CookieAPIEndpoints.documents)
            async let filesTask: FilesListResponse = client.get(CookieAPIEndpoints.files)

            let (workspace, filesResponse) = try await (workspaceTask, filesTask)
            folders = workspace.folders
            documents = workspace.documents
            files = filesResponse.files
            if selectedFolderID == nil {
                selectedFolderID = folders.first?.id
            }
            phase = .loaded
        } catch is CancellationError {
            return
        } catch let error as APIError where error.isOffline {
            if rows.isEmpty {
                phase = .offline
            } else {
                phase = .loaded
            }
        } catch let error as APIError {
            if rows.isEmpty {
                phase = .failed(error.userMessage)
            } else {
                actionError = error.userMessage
                phase = .loaded
            }
        } catch {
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
        guard !data.isEmpty, !isUploading else { return false }
        isUploading = true
        defer { isUploading = false }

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
            files.insert(response.file, at: 0)
            return true
        } catch let error as APIError {
            actionError = error.userMessage
            return false
        } catch {
            actionError = "Couldn’t upload that file. Try again."
            return false
        }
    }

    public func saveLink(rawURL: String, title: String? = nil) async -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = parsed.host, !host.isEmpty
        else {
            actionError = "Enter a valid web link starting with http:// or https://."
            return false
        }

        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? host

        isUploading = true
        defer { isUploading = false }

        do {
            let response: DocumentSingleResponse = try await client.post(
                CookieAPIEndpoints.documents,
                body: CreateDocumentLinkRequest(
                    title: resolvedTitle,
                    url: parsed.absoluteString,
                    folderId: selectedFolderID
                ),
                encoder: .cookieCamelCase(),
                decoder: .cookieAPI()
            )
            documents.insert(response.document, at: 0)
            return true
        } catch let error as APIError {
            actionError = error.userMessage
            return false
        } catch {
            actionError = "Couldn’t save that link. Try again."
            return false
        }
    }

    public func resetForSignOut() {
        phase = .idle
        folders = []
        files = []
        documents = []
        selectedFolderID = nil
        isUploading = false
        actionError = nil
    }
}
