import Foundation

/// One draft summary returned by `GET /drafts` (camelCase).
public struct DraftSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let to: String
    public let subject: String
    public let preview: String?
    public let replyToMessageId: String?
    public let updatedAt: String?
    public let isAiGenerated: Bool

    public init(
        id: String,
        to: String,
        subject: String,
        preview: String? = nil,
        replyToMessageId: String? = nil,
        updatedAt: String? = nil,
        isAiGenerated: Bool = false
    ) {
        self.id = id
        self.to = to
        self.subject = subject
        self.preview = preview
        self.replyToMessageId = replyToMessageId
        self.updatedAt = updatedAt
        self.isAiGenerated = isAiGenerated
    }

    private enum CodingKeys: String, CodingKey {
        case id, to, subject, preview, replyToMessageId, updatedAt, isAiGenerated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        to = try container.decodeIfPresent(String.self, forKey: .to) ?? ""
        subject = try container.decodeIfPresent(String.self, forKey: .subject) ?? ""
        preview = try container.decodeIfPresent(String.self, forKey: .preview)
        replyToMessageId = try container.decodeIfPresent(String.self, forKey: .replyToMessageId)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        isAiGenerated = try container.decodeIfPresent(Bool.self, forKey: .isAiGenerated) ?? false
    }
}

public struct DraftListResponse: Codable, Equatable, Sendable {
    public let drafts: [DraftSummary]

    public init(drafts: [DraftSummary]) {
        self.drafts = drafts
    }
}

/// Full draft returned by `GET /drafts/:id`, `POST /drafts`, and `PATCH /drafts/:id` (camelCase).
public struct DraftDetail: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let to: String
    public let subject: String
    public let text: String
    public let replyToMessageId: String?
    public let updatedAt: String?
    public let isAiGenerated: Bool

    public init(
        id: String,
        to: String,
        subject: String,
        text: String,
        replyToMessageId: String? = nil,
        updatedAt: String? = nil,
        isAiGenerated: Bool = false
    ) {
        self.id = id
        self.to = to
        self.subject = subject
        self.text = text
        self.replyToMessageId = replyToMessageId
        self.updatedAt = updatedAt
        self.isAiGenerated = isAiGenerated
    }

    private enum CodingKeys: String, CodingKey {
        case id, to, subject, text, replyToMessageId, updatedAt, isAiGenerated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        to = try container.decodeIfPresent(String.self, forKey: .to) ?? ""
        subject = try container.decodeIfPresent(String.self, forKey: .subject) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        replyToMessageId = try container.decodeIfPresent(String.self, forKey: .replyToMessageId)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        isAiGenerated = try container.decodeIfPresent(Bool.self, forKey: .isAiGenerated) ?? false
    }
}

public struct DraftDetailResponse: Codable, Equatable, Sendable {
    public let draft: DraftDetail

    public init(draft: DraftDetail) {
        self.draft = draft
    }
}

/// Request body for `POST /drafts` and `PATCH /drafts/:id` (camelCase).
public struct DraftSaveRequest: Encodable, Equatable, Sendable {
    public let to: String
    public let subject: String
    public let text: String
    public let replyToMessageId: String?
    public let expectedUpdatedAt: String?

    public init(
        to: String,
        subject: String,
        text: String,
        replyToMessageId: String? = nil,
        expectedUpdatedAt: String? = nil
    ) {
        self.to = to
        self.subject = subject
        self.text = text
        self.replyToMessageId = replyToMessageId
        self.expectedUpdatedAt = expectedUpdatedAt
    }
}

/// Request body for `POST /send` (camelCase). `requestId` is an idempotency key
/// so retrying a failed network attempt never double-sends the same message.
public struct SendEmailRequest: Encodable, Equatable, Sendable {
    public let to: String
    public let subject: String
    public let text: String
    public let replyToMessageId: String?
    public let requestId: String

    public init(
        to: String,
        subject: String,
        text: String,
        replyToMessageId: String? = nil,
        requestId: String = UUID().uuidString
    ) {
        self.to = to
        self.subject = subject
        self.text = text
        self.replyToMessageId = replyToMessageId
        self.requestId = requestId
    }
}

public struct SendEmailResponse: Codable, Equatable, Sendable {
    public let id: String?
    public let messageId: String?

    public init(id: String? = nil, messageId: String? = nil) {
        self.id = id
        self.messageId = messageId
    }
}

/// Request body for `POST /compose` on `ai-api.infinitywave.online` (camelCase).
public struct AIComposeRequest: Encodable, Equatable, Sendable {
    public let mode: String
    public let instruction: String
    public let to: String?
    public let subject: String?
    public let existingText: String?
    public let replyToMessageId: String?

    public init(
        instruction: String,
        to: String? = nil,
        subject: String? = nil,
        existingText: String? = nil,
        replyToMessageId: String? = nil
    ) {
        self.mode = "draft"
        self.instruction = instruction
        self.to = to
        self.subject = subject
        self.existingText = existingText
        self.replyToMessageId = replyToMessageId
    }
}

public struct AIComposeDraft: Codable, Equatable, Sendable {
    public let subject: String
    public let text: String

    public init(subject: String, text: String) {
        self.subject = subject
        self.text = text
    }
}

public struct AIComposeResponse: Codable, Equatable, Sendable {
    public let draft: AIComposeDraft

    public init(draft: AIComposeDraft) {
        self.draft = draft
    }
}

/// Captures an archived email so the user can immediately undo it, restoring the
/// row in place and unarchiving on the server.
public struct UndoableArchive: Equatable, Identifiable, Sendable {
    public let id: String
    public let email: EmailSummary
    public let locations: [(segment: MailSegment, index: Int)]

    public init(email: EmailSummary, locations: [(segment: MailSegment, index: Int)]) {
        self.id = email.id
        self.email = email
        self.locations = locations
    }

    public static func == (lhs: UndoableArchive, rhs: UndoableArchive) -> Bool {
        lhs.id == rhs.id && lhs.email == rhs.email
    }
}
