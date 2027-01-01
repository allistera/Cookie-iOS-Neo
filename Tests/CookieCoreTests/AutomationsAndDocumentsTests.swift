import Foundation
import Testing

#if COOKIE_APP_TESTS
    @testable import Cookie
#else
    @testable import CookieCore
#endif

private actor StubAutomationsDocsNetwork: MailNetworking {
    var automations: [AutomationItem] = []
    var folders: [DocumentFolder] = []
    var files: [SavedFile] = []
    var documents: [DocumentSummary] = []
    var uploadedFilenames: [String] = []
    var uploadedFolders: [String?] = []

    func configure(
        automations: [AutomationItem],
        folders: [DocumentFolder],
        files: [SavedFile]
    ) {
        self.automations = automations
        self.folders = folders
        self.files = files
    }

    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if endpoint.path == "/automations" {
            let data = try JSONEncoder.cookieCamelCase().encode(AutomationsResponse(automations: automations))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/documents" {
            let data = try JSONEncoder.cookieAPI().encode(
                DocumentsWorkspaceResponse(folders: folders, documents: documents)
            )
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/files" {
            let folder = endpoint.queryItems.first { $0.name == "folder" }?.value
            let listing = FilesListResponse(files: files.filter { $0.folderId == folder })
            let data = try JSONEncoder.cookieAPI().encode(listing)
            return try decoder.decode(Response.self, from: data)
        }
        throw APIError.server(status: 404)
    }

    func post<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if endpoint.path == "/automations", let create = body as? CreateAutomationRequest {
            let created = AutomationItem(
                id: "auto-new",
                name: create.name,
                instruction: create.instruction,
                enabled: true
            )
            automations.append(created)
            let data = try JSONEncoder.cookieCamelCase().encode(AutomationSingleResponse(automation: created))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/documents", let create = body as? CreateDocumentLinkRequest {
            let created = DocumentSummary(
                id: "doc-link-1",
                folderId: create.folderId,
                title: create.title,
                updatedAt: Date(),
                createdAt: Date()
            )
            documents.append(created)
            let data = try JSONEncoder.cookieAPI().encode(DocumentSingleResponse(document: created))
            return try decoder.decode(Response.self, from: data)
        }
        throw APIError.server(status: 404)
    }

    func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if endpoint.path == "/documents", let update = body as? UpdateDocumentLinkRequest,
            let document = documents.first(where: { $0.id == update.id })
        {
            let data = try JSONEncoder.cookieAPI().encode(DocumentSingleResponse(document: document))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/automations", let update = body as? UpdateAutomationRequest {
            if let index = automations.firstIndex(where: { $0.id == update.id }) {
                automations[index].enabled = update.enabled
                let data = try JSONEncoder.cookieCamelCase().encode(
                    AutomationSingleResponse(automation: automations[index])
                )
                return try decoder.decode(Response.self, from: data)
            }
        }
        throw APIError.server(status: 404)
    }

    func put<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        throw APIError.server(status: 404)
    }

    func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        throw APIError.server(status: 404)
    }

    func uploadMultipart<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        fileData: Data,
        filename: String,
        mimeType: String,
        extraFields: [String: String],
        decoder: JSONDecoder
    ) async throws -> Response {
        uploadedFilenames.append(filename)
        uploadedFolders.append(extraFields["folder"])
        let uploaded = SavedFile(
            id: "file-uploaded",
            folderId: extraFields["folder"],
            name: filename,
            mimeType: mimeType,
            sizeBytes: fileData.count,
            createdAt: Date(),
            updatedAt: Date()
        )
        files.insert(uploaded, at: 0)
        let data = try JSONEncoder.cookieAPI().encode(FileUploadResponse(file: uploaded))
        return try decoder.decode(Response.self, from: data)
    }
}

@Suite("Automations and Documents")
struct AutomationsAndDocumentsTests {
    @Test("Automations counts running rules, toggles enabled state, and creates from natural language")
    @MainActor
    func automationsToggleAndCreate() async {
        let client = StubAutomationsDocsNetwork()
        let first = AutomationItem(
            id: "a-1",
            name: "When a message has a deadline",
            instruction: "Add it to Today",
            enabled: true
        )
        let second = AutomationItem(
            id: "a-2",
            name: "When someone asks to meet",
            instruction: "Offer times when I'm free",
            enabled: false
        )
        await client.configure(automations: [first, second], folders: [], files: [])

        let store = AutomationsStore(client: client)
        await store.refresh()
        #expect(store.runningCount == 1)

        let toggled = await store.setEnabled(second, enabled: true)
        #expect(toggled == true)
        #expect(store.runningCount == 2)

        store.draftPrompt = "When a parcel is on its way, track it in Paper trail"
        let created = await store.createFromNaturalLanguage()
        #expect(created == true)
        #expect(store.runningCount == 3)
        #expect(store.draftPrompt.isEmpty)
        #expect(store.automations.last?.name == "When a parcel is on its way")
        #expect(store.automations.last?.instruction == "When a parcel is on its way, track it in Paper trail")
    }

    @Test("Documents uploads scanned PDFs to selected folder and validates pasted links")
    @MainActor
    func documentsUploadAndLinkValidation() async {
        let client = StubAutomationsDocsNetwork()
        let work = DocumentFolder(id: "fld-work", title: "Work")
        let home = DocumentFolder(id: "fld-home", title: "Home")
        let existing = SavedFile(
            id: "f-1",
            folderId: "fld-home",
            name: "Home insurance policy.pdf",
            mimeType: "application/pdf",
            updatedAt: ISO8601Date.parse("2026-12-22T10:00:00Z")
        )
        await client.configure(automations: [], folders: [work, home], files: [existing])

        let store = DocumentsStore(client: client)
        await store.refresh()
        #expect(store.rows.count == 1)
        #expect(store.rows[0].metadataLine == "PDF, Home")
        #expect(store.selectedFolderID == "fld-work")

        // Upload scanned PDF into Work folder.
        let uploaded = await store.uploadFile(
            data: Data("%PDF-1.4 sample".utf8),
            filename: "Scanned-2026-12-31.pdf",
            mimeType: "application/pdf"
        )
        #expect(uploaded == true)
        #expect(await client.uploadedFilenames == ["Scanned-2026-12-31.pdf"])
        #expect(await client.uploadedFolders == ["fld-work"])
        #expect(store.rows.count == 2)

        let reopened = DocumentsStore(client: client)
        await reopened.refresh()
        #expect(Set(reopened.files.compactMap(\.folderId)) == ["fld-home", "fld-work"])

        // Reject unsafe link scheme, accept https link.
        let rejected = await store.saveLink(rawURL: "javascript:alert(1)")
        #expect(rejected == false)
        #expect(store.actionError != nil)

        let saved = await store.saveLink(rawURL: "https://cookie.example/handbook", title: "Team handbook")
        #expect(saved == true)
        #expect(store.rows.count == 3)
    }
}
