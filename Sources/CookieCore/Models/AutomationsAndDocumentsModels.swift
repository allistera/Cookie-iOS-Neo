import Foundation

// MARK: - Automations

public struct AutomationItem: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var instruction: String
    public var enabled: Bool
    public let system: Bool

    public init(
        id: String,
        name: String,
        instruction: String,
        enabled: Bool,
        system: Bool = false
    ) {
        self.id = id
        self.name = name
        self.instruction = instruction
        self.enabled = enabled
        self.system = system
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, instruction, enabled, system
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Automation"
        instruction = try container.decodeIfPresent(String.self, forKey: .instruction) ?? ""
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        system = try container.decodeIfPresent(Bool.self, forKey: .system) ?? false
    }
}

public struct AutomationsResponse: Codable, Equatable, Sendable {
    public let automations: [AutomationItem]

    public init(automations: [AutomationItem]) {
        self.automations = automations
    }
}

public struct AutomationSingleResponse: Codable, Equatable, Sendable {
    public let automation: AutomationItem

    public init(automation: AutomationItem) {
        self.automation = automation
    }
}

public struct UpdateAutomationRequest: Encodable, Equatable, Sendable {
    public let id: String
    public let enabled: Bool

    public init(id: String, enabled: Bool) {
        self.id = id
        self.enabled = enabled
    }
}

public struct AutomationEventTrigger: Encodable, Equatable, Sendable {
    public let type = "event"
    public let event = "email_received"
    public let timeZone: String

    public init(timeZone: String = TimeZone.current.identifier) {
        self.timeZone = timeZone
    }
}

public struct CreateAutomationRequest: Encodable, Equatable, Sendable {
    public let name: String
    public let instruction: String
    public let trigger: AutomationEventTrigger
    public let useCookieMcp: Bool

    public init(
        name: String,
        instruction: String,
        trigger: AutomationEventTrigger = AutomationEventTrigger(),
        useCookieMcp: Bool = true
    ) {
        self.name = name
        self.instruction = instruction
        self.trigger = trigger
        self.useCookieMcp = useCookieMcp
    }
}

// MARK: - Documents & Files

public struct DocumentFolder: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let parentId: String?
    public let title: String

    public init(id: String, parentId: String? = nil, title: String) {
        self.id = id
        self.parentId = parentId
        self.title = title
    }
}

public struct DocumentSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let folderId: String?
    public let title: String
    public let updatedAt: Date?
    public let createdAt: Date?

    public init(
        id: String,
        folderId: String? = nil,
        title: String,
        updatedAt: Date? = nil,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.folderId = folderId
        self.title = title
        self.updatedAt = updatedAt
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, folderId, title, updatedAt, createdAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        folderId = try container.decodeIfPresent(String.self, forKey: .folderId)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Untitled"
        updatedAt = try? container.decodeIfPresent(Date.self, forKey: .updatedAt)
        createdAt = try? container.decodeIfPresent(Date.self, forKey: .createdAt)
    }
}

public struct DocumentsWorkspaceResponse: Codable, Equatable, Sendable {
    public let folders: [DocumentFolder]
    public let documents: [DocumentSummary]

    public init(folders: [DocumentFolder] = [], documents: [DocumentSummary] = []) {
        self.folders = folders
        self.documents = documents
    }

    private enum CodingKeys: String, CodingKey {
        case folders, documents
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folders = (try? container.decodeIfPresent([DocumentFolder].self, forKey: .folders)) ?? []
        documents = (try? container.decodeIfPresent([DocumentSummary].self, forKey: .documents)) ?? []
    }
}

/// GET /documents?view=meta — folders and navigation metadata. Older Workers
/// and fixtures may still include `documents`.
public struct DocumentsMetaResponse: Codable, Equatable, Sendable {
    public let folders: [DocumentFolder]
    public let documents: [DocumentSummary]?
    public let unchanged: Bool
    public let version: String?

    public init(
        folders: [DocumentFolder] = [],
        documents: [DocumentSummary]? = nil,
        unchanged: Bool = false,
        version: String? = nil
    ) {
        self.folders = folders
        self.documents = documents
        self.unchanged = unchanged
        self.version = version
    }

    private enum CodingKeys: String, CodingKey {
        case folders, documents, unchanged, version
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folders = (try? container.decodeIfPresent([DocumentFolder].self, forKey: .folders)) ?? []
        documents = try? container.decodeIfPresent([DocumentSummary].self, forKey: .documents)
        unchanged = try container.decodeIfPresent(Bool.self, forKey: .unchanged) ?? false
        version = try container.decodeIfPresent(String.self, forKey: .version)
    }
}

/// GET /documents?view=page — newest first, 100 a page.
public struct DocumentsPageResponse: Codable, Equatable, Sendable {
    public let documents: [DocumentSummary]
    public let nextCursor: String?

    public init(documents: [DocumentSummary] = [], nextCursor: String? = nil) {
        self.documents = documents
        self.nextCursor = nextCursor
    }

    private enum CodingKeys: String, CodingKey {
        case documents, nextCursor
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        documents = (try? container.decodeIfPresent([DocumentSummary].self, forKey: .documents)) ?? []
        nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor)
    }
}

public struct SavedFile: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let folderId: String?
    public let name: String
    public let mimeType: String?
    public let sizeBytes: Int?
    public let createdAt: Date?
    public let updatedAt: Date?

    public init(
        id: String,
        folderId: String? = nil,
        name: String,
        mimeType: String? = nil,
        sizeBytes: Int? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.folderId = folderId
        self.name = name
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var kindLabel: String {
        let mime = (mimeType ?? "").lowercased()
        let lowerName = name.lowercased()
        if mime.contains("pdf") || lowerName.hasSuffix(".pdf") { return "PDF" }
        if mime.contains("word") || mime.contains("officedocument.wordprocessingml")
            || lowerName.hasSuffix(".docx") || lowerName.hasSuffix(".doc")
        {
            return "Word"
        }
        if mime.hasPrefix("image/") || lowerName.hasSuffix(".png") || lowerName.hasSuffix(".jpg") {
            return "Image"
        }
        return "File"
    }

    public var displayTitle: String {
        if let dot = name.lastIndex(of: "."), dot > name.startIndex {
            return String(name[..<dot])
        }
        return name
    }
}

public struct FilesListResponse: Codable, Equatable, Sendable {
    public static let folderFileCap = 500

    public let files: [SavedFile]
    public let truncated: Bool?
    public let truncatedWasPresent: Bool

    public init(files: [SavedFile] = [], truncated: Bool? = nil) {
        self.files = files
        self.truncated = truncated
        self.truncatedWasPresent = truncated != nil
    }

    /// A folder listing is complete only when the Worker says so, or when a
    /// missing flag still returned fewer than the silent 500-file cap.
    public var isComplete: Bool {
        if truncated == true { return false }
        if truncatedWasPresent { return truncated != true }
        return files.count < Self.folderFileCap
    }

    private enum CodingKeys: String, CodingKey {
        case files, truncated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        files = (try? container.decodeIfPresent([SavedFile].self, forKey: .files)) ?? []
        truncatedWasPresent = container.contains(.truncated)
        truncated = try container.decodeIfPresent(Bool.self, forKey: .truncated)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(files, forKey: .files)
        if truncatedWasPresent {
            try container.encodeIfPresent(truncated, forKey: .truncated)
        }
    }
}

public struct FileUploadResponse: Codable, Equatable, Sendable {
    public let file: SavedFile

    public init(file: SavedFile) {
        self.file = file
    }
}

public struct DocumentLinkBlockData: Encodable, Equatable, Sendable {
    public let text: String
    public init(text: String) { self.text = text }
}

public struct DocumentLinkBlock: Encodable, Equatable, Sendable {
    public let type: String
    public let data: DocumentLinkBlockData

    public init(url: String) {
        self.type = "paragraph"
        self.data = DocumentLinkBlockData(text: url)
    }
}

public struct CreateDocumentLinkRequest: Encodable, Equatable, Sendable {
    public let title: String
    public let folderId: String?
    public let kind = "document"

    public init(title: String, folderId: String?) {
        self.title = title
        self.folderId = folderId
    }
}

public struct UpdateDocumentLinkRequest: Encodable, Equatable, Sendable {
    public let id: String
    public let updatedAt: Date?
    public let blocks: [DocumentLinkBlock]

    public init(document: DocumentSummary, url: String) {
        id = document.id
        updatedAt = document.updatedAt
        blocks = [DocumentLinkBlock(url: url)]
    }
}

public struct DocumentSingleResponse: Codable, Equatable, Sendable {
    public let document: DocumentSummary

    public init(document: DocumentSummary) {
        self.document = document
    }
}

public struct UnifiedDocumentRow: Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let kindLabel: String
    public let folderName: String?
    public let date: Date

    public init(
        id: String,
        title: String,
        kindLabel: String,
        folderName: String?,
        date: Date
    ) {
        self.id = id
        self.title = title
        self.kindLabel = kindLabel
        self.folderName = folderName
        self.date = date
    }

    public var metadataLine: String {
        if let folderName, !folderName.isEmpty {
            return "\(kindLabel), \(folderName)"
        }
        return kindLabel
    }

    public func formattedDate(
        relativeTo now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_GB")
    ) -> String {
        let format =
            calendar.component(.year, from: date) == calendar.component(.year, from: now)
            ? "d MMM"
            : "d MMM yyyy"
        return CookieDateFormatters.format(date, dateFormat: format, calendar: calendar, locale: locale)
    }
}
