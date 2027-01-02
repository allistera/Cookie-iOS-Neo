import Foundation

enum UITestLaunchConfig {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-UITesting")
    }

    static var isEmptyInbox: Bool {
        ProcessInfo.processInfo.arguments.contains("-EmptyInbox")
    }

    static var isOfflineMode: Bool {
        ProcessInfo.processInfo.arguments.contains("-OfflineMode")
    }

    static var startsSignedOut: Bool {
        ProcessInfo.processInfo.arguments.contains("-SignedOut")
    }

    static var isReturningAfterAway: Bool {
        ProcessInfo.processInfo.arguments.contains("-ReturningAfterAway")
    }
}

@MainActor
final class UITestCredentialsSource: CredentialsSource {
    var hasStoredCredentials: Bool

    init(signedIn: Bool) {
        self.hasStoredCredentials = signedIn
    }

    func storedProfile() -> UserProfile? {
        hasStoredCredentials ? UserProfile(name: "Allister Antosik", email: "allister@cookie.example") : nil
    }

    func signIn() async throws {
        hasStoredCredentials = true
    }

    func accessToken() async throws -> String { "ui-test-token" }
    func renewedAccessToken() async throws -> String { "ui-test-token" }
    func clear() throws { hasStoredCredentials = false }
    func endWebSession() async {}
}

private struct UITestSearchWire: Encodable {
    let query: String
    let results: [EmailSummary]
    let estimatedTotalHits: Int
}

actor UITestMailClient: MailNetworking {
    private let isOffline: Bool
    private var needsYou: [EmailSummary]
    private var feed: [EmailSummary]
    private var paperTrail: [EmailSummary]
    private var archived: [String: EmailSummary] = [:]
    private var bodies: [String: MessageBody]
    private var drafts: [String: DraftDetail]
    private var todayTasks: [TodayTask]
    private var events: [CalendarEvent]
    private var timelineItems: [TimelineItem]
    private var planProjects: [TaskProject]
    private var planItems: [PlanTaskItem]
    private var automations: [AutomationItem]
    private var docFolders: [DocumentFolder]
    private var docFiles: [SavedFile]
    private var docItems: [DocumentSummary]

    init(emptyInbox: Bool, offline: Bool) {
        self.isOffline = offline
        let now = Date()
        let cal = Calendar.current
        let day: TimeInterval = 86_400
        let todayISO = CalendarDayFormat.isoDate(now, calendar: cal)
        let inTwoDaysISO = CalendarDayFormat.isoDate(cal.date(byAdding: .day, value: 2, to: now) ?? now, calendar: cal)
        let inTwentyDaysISO = CalendarDayFormat.isoDate(
            cal.date(byAdding: .day, value: 20, to: now) ?? now, calendar: cal)
        let leaveStartISO = CalendarDayFormat.isoDate(
            cal.date(byAdding: .day, value: -7, to: now) ?? now, calendar: cal)
        let leaveEndISO = CalendarDayFormat.isoDate(cal.date(byAdding: .day, value: -1, to: now) ?? now, calendar: cal)

        let nextStartDate = cal.date(byAdding: .hour, value: 2, to: now) ?? now
        let nextTimeFormatter = DateFormatter()
        nextTimeFormatter.dateFormat = "HH:mm"
        nextTimeFormatter.calendar = cal
        let nextStartString = nextTimeFormatter.string(from: nextStartDate)

        let timesheet = EmailSummary(
            id: "msg-timesheet",
            fromName: "Abhishek Goenka",
            fromAddress: "abhishek@company.example",
            subject: "December timesheet approval",
            snippet: "Submit by 31 December to avoid delayed pay.",
            aiPreview: "Submit by 31 December to avoid delayed pay.",
            sentAt: now.addingTimeInterval(-5 * day),
            isUnread: true
        )
        let renewal = EmailSummary(
            id: "msg-renewal",
            fromName: "Namecheap Renewals",
            fromAddress: "renewals@namecheap.example",
            subject: "allisterantosik.com expires in 30 days",
            snippet: "The auto-renewal couldn't be processed. Renew by 20 January.",
            aiPreview: "The auto-renewal couldn't be processed. Renew by 20 January.",
            sentAt: now.addingTimeInterval(-8 * day),
            isUnread: true
        )
        let newsletter = EmailSummary(
            id: "msg-feed-1",
            fromName: "Swift Weekly",
            fromAddress: "digest@swiftweekly.example",
            subject: "Concurrency improvements in Swift 6",
            snippet: "Highlights from this week's evolution proposals and benchmarks.",
            aiPreview: "Highlights from this week's evolution proposals and benchmarks.",
            sentAt: now.addingTimeInterval(-3600),
            isUnread: false,
            labels: [EmailLabel(name: "Newsletters")]
        )
        let receipt = EmailSummary(
            id: "msg-paper-1",
            fromName: "Railcard Receipts",
            fromAddress: "receipts@rail.example",
            subject: "Your booking confirmation for 29 December",
            snippet: "Total paid £34.50. Reference UK-88412.",
            aiPreview: "Total paid £34.50. Reference UK-88412.",
            sentAt: now.addingTimeInterval(-2 * day),
            isUnread: false,
            labels: [EmailLabel(name: "Paper Trail")]
        )

        self.needsYou = emptyInbox ? [] : [timesheet, renewal]
        self.feed = emptyInbox ? [] : [newsletter]
        self.paperTrail = emptyInbox ? [] : [receipt]

        self.bodies = [
            "msg-timesheet": MessageBody(
                id: "msg-timesheet",
                subject: "December timesheet approval",
                bodyHtml: """
                    <p>Hi Allister,</p>
                    <p>Only 3 billable days are logged, and approval is pending. The IntelStack portal shows no submission.</p>
                    <p>Please submit by 31 December and resolve approval by 6 January to avoid delayed pay.</p>
                    <img src="https://tracker.example/track/open?id=1" width="1" height="1" />
                    <img src="https://cdn.company.example/logo.png" alt="Company logo" width="160" height="40" />
                    <script>document.body.innerHTML = 'PWNED';</script>
                    """,
                bodyText:
                    "Hi Allister, Only 3 billable days are logged, and approval is pending. Submit by 31 December.",
                threadSummary:
                    "Only 3 billable days are logged, and approval is pending.\nThe IntelStack portal shows no submission.\nSubmit by 31 December and resolve approval by 6 January to avoid delayed pay."
            ),
            "msg-renewal": MessageBody(
                id: "msg-renewal",
                subject: "allisterantosik.com expires in 30 days",
                bodyHtml:
                    "<p>Your domain <strong>allisterantosik.com</strong> expires on 20 January.</p><p>Update your payment method to renew.</p>",
                bodyText: "Your domain allisterantosik.com expires on 20 January. Update your payment method to renew.",
                threadSummary:
                    "Auto-renewal failed for allisterantosik.com.\nRenew by 20 January to avoid interruption."
            ),
            "msg-feed-1": MessageBody(
                id: "msg-feed-1",
                subject: "Concurrency improvements in Swift 6",
                bodyHtml: "<p>This week we look at isolation regions and Sendable inference.</p>",
                bodyText: "This week we look at isolation regions and Sendable inference.",
                threadSummary: "Summary of Swift 6 concurrency proposals."
            ),
            "msg-paper-1": MessageBody(
                id: "msg-paper-1",
                subject: "Your booking confirmation for 29 December",
                bodyHtml: "<p>Booking reference UK-88412. Total paid £34.50.</p>",
                bodyText: "Booking reference UK-88412. Total paid £34.50.",
                threadSummary: "Confirmed rail booking for 29 December, total £34.50."
            ),
        ]

        if emptyInbox {
            self.drafts = [:]
            self.todayTasks = []
            self.events = []
            self.timelineItems = []
            self.planProjects = []
            self.planItems = []
            self.automations = []
            self.docFolders = []
            self.docFiles = []
            self.docItems = []
        } else {
            let tomorrowISO = CalendarDayFormat.isoDate(
                cal.date(byAdding: .day, value: 1, to: now) ?? now, calendar: cal)
            self.automations = [
                AutomationItem(
                    id: "auto-deadline",
                    name: "When a message has a deadline",
                    instruction: "Add it to Today",
                    enabled: true
                ),
                AutomationItem(
                    id: "auto-answer",
                    name: "When someone needs an answer",
                    instruction: "Draft a reply for me to check",
                    enabled: true
                ),
                AutomationItem(
                    id: "auto-newsletter",
                    name: "When a newsletter arrives",
                    instruction: "File it in Feed",
                    enabled: true
                ),
                AutomationItem(
                    id: "auto-bill",
                    name: "When a bill or receipt arrives",
                    instruction: "File it in Paper trail",
                    enabled: true
                ),
                AutomationItem(
                    id: "auto-meet",
                    name: "When someone asks to meet",
                    instruction: "Offer times when I'm free",
                    enabled: false
                ),
            ]
            self.docFolders = [
                DocumentFolder(id: "fld-work", title: "Work"),
                DocumentFolder(id: "fld-home", title: "Home"),
                DocumentFolder(id: "fld-side", title: "Side projects"),
            ]
            self.docFiles = [
                SavedFile(
                    id: "file-insurance",
                    folderId: "fld-home",
                    name: "Home insurance policy.pdf",
                    mimeType: "application/pdf",
                    updatedAt: now.addingTimeInterval(-7 * day)
                ),
                SavedFile(
                    id: "file-reliability",
                    folderId: "fld-work",
                    name: "Reliability review notes.docx",
                    mimeType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                    updatedAt: now.addingTimeInterval(-11 * day)
                ),
                SavedFile(
                    id: "file-garden",
                    folderId: "fld-side",
                    name: "Garden room drawings.pdf",
                    mimeType: "application/pdf",
                    updatedAt: now.addingTimeInterval(-18 * day)
                ),
            ]
            self.docItems = []
            self.planProjects = [
                TaskProject(id: "sec-work", parentId: nil, name: "Work", position: 0),
                TaskProject(id: "proj-admin", parentId: "sec-work", name: "Admin", position: 0),
                TaskProject(id: "proj-reliability", parentId: "sec-work", name: "Platform reliability", position: 1),
                TaskProject(id: "sec-home", parentId: nil, name: "Home", position: 1),
                TaskProject(id: "proj-insurance", parentId: "sec-home", name: "House insurance", position: 0),
                TaskProject(id: "sec-side", parentId: nil, name: "Side projects", position: 2),
                TaskProject(id: "proj-garden", parentId: "sec-side", name: "Garden room", position: 0),
            ]
            self.planItems = [
                PlanTaskItem(
                    id: "pt-timesheet",
                    projectId: "proj-admin",
                    content: "Submit December timesheet",
                    dueDate: tomorrowISO,
                    dueTime: "10:00",
                    durationMinutes: 30,
                    position: 0
                ),
                PlanTaskItem(
                    id: "pt-sub-1",
                    projectId: "proj-admin",
                    parentId: "pt-timesheet",
                    content: "Add the missing days",
                    position: 0
                ),
                PlanTaskItem(
                    id: "pt-sub-2",
                    projectId: "proj-admin",
                    parentId: "pt-timesheet",
                    content: "Ask Abhishek to approve it",
                    position: 1
                ),
                PlanTaskItem(
                    id: "pt-renewal",
                    projectId: "proj-admin",
                    content: "Renew allisterantosik.com",
                    dueDate: inTwentyDaysISO,
                    position: 1
                ),
                PlanTaskItem(
                    id: "pt-insurance",
                    projectId: "proj-insurance",
                    content: "Confirm home policy renewal",
                    position: 0,
                    completedAt: now.addingTimeInterval(-day)
                ),
            ]
            self.drafts = [
                "draft-timesheet": DraftDetail(
                    id: "draft-timesheet",
                    to: "abhishek@company.example",
                    subject: "December timesheet approval",
                    text:
                        "Hi Abhishek,\n\nThanks for the reminder. I'll submit the missing December days by the 31st. Could you approve them once they're in?\n\nAllister",
                    replyToMessageId: "msg-timesheet",
                    updatedAt: ISO8601Date.format(now),
                    isAiGenerated: true
                )
            ]
            self.todayTasks = [
                TodayTask(
                    id: "task-timesheet",
                    source: "email",
                    content: "Submit your December timesheet",
                    description: "Only 3 billable days are logged.",
                    dueDate: inTwoDaysISO,
                    messageId: "msg-timesheet"
                ),
                TodayTask(
                    id: "task-renewal",
                    source: "email",
                    content: "Renew allisterantosik.com",
                    description: "The automatic renewal didn't go through.",
                    dueDate: inTwentyDaysISO,
                    messageId: "msg-renewal"
                ),
            ]
            self.events = [
                CalendarEvent(
                    id: "evt-elsie",
                    title: "Pick up Elsie",
                    date: todayISO,
                    start: nextStartString,
                    duration: 45,
                    allDay: false
                ),
                CalendarEvent(
                    id: "evt-leave-start",
                    title: "Annual leave",
                    date: leaveStartISO,
                    allDay: true
                ),
                CalendarEvent(
                    id: "evt-leave-end",
                    title: "Annual leave",
                    date: leaveEndISO,
                    allDay: true
                ),
            ]
            self.timelineItems = [
                TimelineItem(
                    id: "tl-decision-1",
                    kind: "mail_received",
                    at: now.addingTimeInterval(-day),
                    title: "The change freeze will end on 5 January",
                    person: TimelinePerson(name: "Platform team", address: "platform@company.example"),
                    ref: "msg-timesheet"
                ),
                TimelineItem(
                    id: "tl-decision-2",
                    kind: "mail_received",
                    at: now.addingTimeInterval(-4 * day),
                    title: "The garden room will have timber cladding",
                    person: TimelinePerson(name: "Architect", address: "architect@studio.example"),
                    ref: "msg-renewal"
                ),
                TimelineItem(
                    id: "tl-meeting-1",
                    kind: "mail_received",
                    at: now.addingTimeInterval(-2 * day),
                    title: "Weekly platform review is cancelled",
                    person: TimelinePerson(name: "Platform team", address: "platform@company.example"),
                    ref: "msg-timesheet"
                ),
            ]
        }
    }

    func get<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if isOffline { throw APIError.offline }
        let snakeEncoder = JSONEncoder.cookieAPI()
        let camelEncoder = JSONEncoder.cookieCamelCase()

        if endpoint.path == "/emails" {
            let folder = endpoint.queryItems.first(where: { $0.name == "folder" })?.value
            let label = endpoint.queryItems.first(where: { $0.name == "label" })?.value
            let rows: [EmailSummary] =
                switch (folder, label) {
                case ("label", "Newsletters"): feed
                case ("label", "Paper Trail"): paperTrail
                default: needsYou
                }
            let data = try snakeEncoder.encode(EmailsPageResponse(emails: rows, nextCursor: nil))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/messages",
            let id = endpoint.queryItems.first(where: { $0.name == "id" })?.value,
            let body = bodies[id]
        {
            let data = try snakeEncoder.encode(body)
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/drafts" {
            let summaries = drafts.values.map {
                DraftSummary(
                    id: $0.id,
                    to: $0.to,
                    subject: $0.subject,
                    preview: String($0.text.prefix(140)),
                    replyToMessageId: $0.replyToMessageId,
                    updatedAt: $0.updatedAt,
                    isAiGenerated: $0.isAiGenerated
                )
            }
            let data = try camelEncoder.encode(DraftListResponse(drafts: summaries))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path.hasPrefix("/drafts/") {
            let id = String(endpoint.path.dropFirst("/drafts/".count))
            guard let detail = drafts[id] else { throw APIError.server(status: 404) }
            let data = try camelEncoder.encode(DraftDetailResponse(draft: detail))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/automations" {
            let data = try camelEncoder.encode(AutomationsResponse(automations: automations))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/documents" {
            let view = endpoint.queryItems.first { $0.name == "view" }?.value
            if view == "page" {
                let data = try snakeEncoder.encode(DocumentsPageResponse(documents: docItems))
                return try decoder.decode(Response.self, from: data)
            }
            if view == "meta" {
                let data = try snakeEncoder.encode(
                    DocumentsMetaResponse(folders: docFolders, documents: docItems)
                )
                return try decoder.decode(Response.self, from: data)
            }
            let data = try snakeEncoder.encode(DocumentsWorkspaceResponse(folders: docFolders, documents: docItems))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/files" {
            let folder = endpoint.queryItems.first { $0.name == "folder" }?.value
            let listingFiles: [SavedFile]
            if folder == nil || folder == "root" {
                listingFiles = docFiles.filter { $0.folderId == nil }
            } else {
                listingFiles = docFiles.filter { $0.folderId == folder }
            }
            let listing = FilesListResponse(files: listingFiles)
            let data = try JSONEncoder.cookieAPI().encode(listing)
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/projects" {
            let data = try camelEncoder.encode(TaskProjectsResponse(projects: planProjects))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/task-items" {
            let data = try camelEncoder.encode(PlanTaskItemsResponse(items: planItems))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/tasks" {
            let data = try snakeEncoder.encode(TodayPayload(tasks: todayTasks, live: TodayLiveSignals()))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/calendar-events" {
            let from = endpoint.queryItems.first(where: { $0.name == "from" })?.value ?? ""
            let to = endpoint.queryItems.first(where: { $0.name == "to" })?.value ?? ""
            let matching = events.filter { event in
                (from.isEmpty || event.date >= from) && (to.isEmpty || event.date <= to)
            }
            let data = try camelEncoder.encode(CalendarEventsResponse(events: matching))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/timeline" {
            let data = try snakeEncoder.encode(TimelineResponse(items: timelineItems))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/search" {
            let query = (endpoint.queryItems.first(where: { $0.name == "q" })?.value ?? "").lowercased()
            let all = needsYou + feed + paperTrail
            let matches = all.filter { email in
                email.senderName.lowercased().contains(query)
                    || email.displaySubject.lowercased().contains(query)
                    || email.previewText.lowercased().contains(query)
            }
            let data = try snakeEncoder.encode(
                UITestSearchWire(query: query, results: matches, estimatedTotalHits: matches.count)
            )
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
        if isOffline { throw APIError.offline }
        let camelEncoder = JSONEncoder.cookieCamelCase()

        if endpoint.path == "/automations", let create = body as? CreateAutomationRequest {
            let item = AutomationItem(
                id: "auto-\(UUID().uuidString.prefix(8))",
                name: create.name,
                instruction: create.instruction,
                enabled: true
            )
            automations.append(item)
            let data = try camelEncoder.encode(AutomationSingleResponse(automation: item))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/documents", let create = body as? CreateDocumentLinkRequest {
            let doc = DocumentSummary(
                id: "doc-\(UUID().uuidString.prefix(8))",
                folderId: create.folderId,
                title: create.title,
                updatedAt: Date(),
                createdAt: Date()
            )
            docItems.insert(doc, at: 0)
            let data = try JSONEncoder.cookieAPI().encode(DocumentSingleResponse(document: doc))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/task-items", let create = body as? CreateTaskItemRequest {
            let item = PlanTaskItem(
                id: "pt-\(UUID().uuidString.prefix(8))",
                projectId: create.projectId,
                parentId: create.parentId,
                content: create.content,
                dueDate: create.dueDate,
                dueTime: create.dueTime,
                durationMinutes: create.durationMinutes,
                timeZone: create.timeZone
            )
            planItems.append(item)
            let data = try camelEncoder.encode(PlanTaskItemResponse(item: item))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/projects", let create = body as? CreateProjectRequest {
            let project = TaskProject(
                id: "proj-\(UUID().uuidString.prefix(8))",
                parentId: create.parentId,
                name: create.name
            )
            planProjects.append(project)
            let data = try camelEncoder.encode(TaskProjectResponse(project: project))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/tasks", let req = body as? CompleteTaskRequest {
            todayTasks.removeAll { $0.id == req.id }
            if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
                return empty
            }
        }

        if endpoint.path == "/send" {
            let data = try camelEncoder.encode(SendEmailResponse(id: "sent-1", messageId: "sent-msg-1"))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/drafts", let save = body as? DraftSaveRequest {
            let id = "draft-\(UUID().uuidString.prefix(8))"
            let detail = DraftDetail(
                id: id,
                to: save.to,
                subject: save.subject,
                text: save.text,
                replyToMessageId: save.replyToMessageId,
                updatedAt: ISO8601Date.format(Date()),
                isAiGenerated: false
            )
            drafts[id] = detail
            let data = try camelEncoder.encode(DraftDetailResponse(draft: detail))
            return try decoder.decode(Response.self, from: data)
        }

        if endpoint.path == "/compose" {
            let response = AIComposeResponse(
                draft: AIComposeDraft(
                    subject: "Re: Follow-up",
                    text: "Thanks for the update. I'll take care of this shortly.\n\nAllister"
                )
            )
            let data = try camelEncoder.encode(response)
            return try decoder.decode(Response.self, from: data)
        }

        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.server(status: 404)
    }

    func patch<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if isOffline { throw APIError.offline }
        let camelEncoder = JSONEncoder.cookieCamelCase()

        if endpoint.path == "/documents", let update = body as? UpdateDocumentLinkRequest,
            let document = docItems.first(where: { $0.id == update.id })
        {
            let data = try JSONEncoder.cookieAPI().encode(DocumentSingleResponse(document: document))
            return try decoder.decode(Response.self, from: data)
        }
        if endpoint.path == "/automations", let update = body as? UpdateAutomationRequest {
            if let index = automations.firstIndex(where: { $0.id == update.id }) {
                automations[index].enabled = update.enabled
                let data = try camelEncoder.encode(AutomationSingleResponse(automation: automations[index]))
                return try decoder.decode(Response.self, from: data)
            }
        }

        if endpoint.path == "/task-items", let update = body as? UpdateTaskItemRequest {
            if let index = planItems.firstIndex(where: { $0.id == update.id }) {
                if let completed = update.completed {
                    planItems[index].completedAt = completed ? Date() : nil
                }
                if let dueDate = update.dueDate {
                    planItems[index].dueDate = dueDate
                }
                if let dueTime = update.dueTime {
                    planItems[index].dueTime = dueTime
                }
                if let duration = update.durationMinutes {
                    planItems[index].durationMinutes = duration
                }
                let data = try camelEncoder.encode(PlanTaskItemResponse(item: planItems[index]))
                return try decoder.decode(Response.self, from: data)
            }
        }

        if endpoint.path.hasPrefix("/drafts/"), let save = body as? DraftSaveRequest {
            let id = String(endpoint.path.dropFirst("/drafts/".count))
            let existingAI = drafts[id]?.isAiGenerated ?? false
            let updated = DraftDetail(
                id: id,
                to: save.to,
                subject: save.subject,
                text: save.text,
                replyToMessageId: save.replyToMessageId,
                updatedAt: ISO8601Date.format(Date()),
                isAiGenerated: existingAI
            )
            drafts[id] = updated
            let data = try camelEncoder.encode(DraftDetailResponse(draft: updated))
            return try decoder.decode(Response.self, from: data)
        }

        if let patch = body as? MessagePatchRequest {
            if patch.isArchived == true {
                if let match = (needsYou + feed + paperTrail).first(where: { $0.id == patch.id }) {
                    archived[patch.id] = match
                }
                needsYou.removeAll { $0.id == patch.id }
                feed.removeAll { $0.id == patch.id }
                paperTrail.removeAll { $0.id == patch.id }
            } else if patch.isArchived == false, let restored = archived.removeValue(forKey: patch.id) {
                if !needsYou.contains(where: { $0.id == restored.id }) {
                    needsYou.insert(restored, at: 0)
                }
            }
            if patch.scheduledFor != nil {
                needsYou.removeAll { $0.id == patch.id }
                feed.removeAll { $0.id == patch.id }
                paperTrail.removeAll { $0.id == patch.id }
            }
            if let unread = patch.isUnread {
                for index in needsYou.indices where needsYou[index].id == patch.id {
                    needsYou[index].isUnread = unread
                }
                for index in feed.indices where feed[index].id == patch.id {
                    feed[index].isUnread = unread
                }
                for index in paperTrail.indices where paperTrail[index].id == patch.id {
                    paperTrail[index].isUnread = unread
                }
            }
        }
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.decoding
    }

    func put<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        body: Body,
        encoder: JSONEncoder,
        decoder: JSONDecoder
    ) async throws -> Response {
        if isOffline { throw APIError.offline }
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.decoding
    }

    func delete<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        decoder: JSONDecoder
    ) async throws -> Response {
        if isOffline { throw APIError.offline }
        if endpoint.path.hasPrefix("/drafts/") {
            let id = String(endpoint.path.dropFirst("/drafts/".count))
            drafts.removeValue(forKey: id)
        }
        if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
            return empty
        }
        throw APIError.decoding
    }

    func uploadMultipart<Response: Decodable & Sendable>(
        _ endpoint: Endpoint,
        fileData: Data,
        filename: String,
        mimeType: String,
        extraFields: [String: String],
        decoder: JSONDecoder
    ) async throws -> Response {
        if isOffline { throw APIError.offline }
        let file = SavedFile(
            id: "file-\(UUID().uuidString.prefix(8))",
            folderId: extraFields["folder"],
            name: filename,
            mimeType: mimeType,
            sizeBytes: fileData.count,
            createdAt: Date(),
            updatedAt: Date()
        )
        docFiles.insert(file, at: 0)
        let data = try JSONEncoder.cookieAPI().encode(FileUploadResponse(file: file))
        return try decoder.decode(Response.self, from: data)
    }
}
