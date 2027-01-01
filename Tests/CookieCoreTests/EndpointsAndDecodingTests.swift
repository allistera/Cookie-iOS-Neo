import Foundation
import Testing
#if COOKIE_APP_TESTS
@testable import Cookie
#else
@testable import CookieCore
#endif

@Suite("Endpoints and Decoding")
struct EndpointsAndDecodingTests {
    @Test("Mail segment endpoints match Cookie Worker routes")
    func segmentEndpoints() {
        #expect(
            CookieAPIEndpoints.emails(segment: .needsYou).url?.absoluteString
                == "https://emails-api.infinitywave.online/emails?folder=inbox&limit=50"
        )
        #expect(
            CookieAPIEndpoints.emails(segment: .feed).url?.absoluteString
                == "https://emails-api.infinitywave.online/emails?folder=label&label=Newsletters&limit=50"
        )
        #expect(
            CookieAPIEndpoints.emails(segment: .paperTrail, before: "cursor-1").url?.absoluteString
                == "https://emails-api.infinitywave.online/emails?folder=label&label=Paper%20Trail&limit=50&before=cursor-1"
        )
        #expect(
            CookieAPIEndpoints.message(id: "abc").url?.absoluteString
                == "https://messages-api.infinitywave.online/messages?id=abc&calendar=deferred"
        )
        #expect(
            CookieAPIEndpoints.searchMail(query: "timesheet").url?.absoluteString
                == "https://search-api.infinitywave.online/search?q=timesheet&scope=mail&limit=25&offset=0"
        )
    }

    @Test("Notifications WebSocket URL includes user and ticket")
    func webSocketURLIncludesUserAndTicket() {
        #expect(
            CookieAPIEndpoints.webSocket(user: "user-1", ticket: "ticket-abc").url?.absoluteString
                == "wss://notifications-api.infinitywave.online/ws?user=user-1&ticket=ticket-abc"
        )
    }

    @Test("Decodes GET /emails payload with AI preview and recipients")
    func decodesEmailsPage() throws {
        let json = """
        {
          "emails": [
            {
              "id": "m-1",
              "from_name": "Abhishek Goenka",
              "from_address": "abhishek@company.example",
              "subject": "December timesheet approval",
              "snippet": "Fallback snippet",
              "ai_preview": "Submit by 31 December to avoid delayed pay.",
              "sent_at": "2026-12-24T09:30:00.123Z",
              "is_unread": true,
              "is_archived": false,
              "is_sent": false,
              "labels": [{"name": "Work", "color": "#18A06D"}]
            }
          ],
          "next_cursor": "2026-12-24T09:30:00.123000Z|m-1"
        }
        """

        let page = try JSONDecoder.cookieAPI().decode(EmailsPageResponse.self, from: Data(json.utf8))
        #expect(page.emails.count == 1)
        #expect(page.nextCursor == "2026-12-24T09:30:00.123000Z|m-1")
        #expect(page.emails[0].senderName == "Abhishek Goenka")
        #expect(page.emails[0].initials == "AG")
        #expect(page.emails[0].previewText == "Submit by 31 December to avoid delayed pay.")
        #expect(page.emails[0].isUnread == true)
    }

    @Test("Encodes PATCH /messages requests with snake_case keys")
    func encodesPatchRequests() throws {
        let archiveData = try JSONEncoder.cookieAPI().encode(
            MessagePatchRequest(id: "m-1", isArchived: true)
        )
        let archiveDict = try JSONSerialization.jsonObject(with: archiveData) as? [String: Any]
        #expect(archiveDict?["id"] as? String == "m-1")
        #expect(archiveDict?["is_archived"] as? Bool == true)
        #expect(archiveDict?["is_unread"] == nil)

        let date = ISO8601Date.parse("2026-12-30T08:00:00.000Z")!
        let snoozeData = try JSONEncoder.cookieAPI().encode(
            MessagePatchRequest(id: "m-2", scheduledFor: date)
        )
        let snoozeDict = try JSONSerialization.jsonObject(with: snoozeData) as? [String: Any]
        #expect(snoozeDict?["scheduled_for"] as? String == "2026-12-30T08:00:00.000Z")
    }
}
