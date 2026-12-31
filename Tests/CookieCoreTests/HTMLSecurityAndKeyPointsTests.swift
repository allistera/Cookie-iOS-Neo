import Foundation
import Testing
#if COOKIE_APP_TESTS
@testable import Cookie
#else
@testable import CookieCore
#endif

@Suite("Email HTML Security and Key Points")
struct HTMLSecurityAndKeyPointsTests {
    @Test("Strips 1x1 tracking pixels and known tracker URLs while keeping normal images")
    func stripsTrackers() {
        let html = """
        <p>Hello</p>
        <img src="https://example.com/pixel.gif" width="1" height="1">
        <img src="https://mail.example/track/open?id=42" width="10" height="10">
        <img src="https://cdn.example.com/photo.jpg" width="600" height="400">
        """

        let cleaned = TrackingImages.removingTrackers(from: html)
        #expect(!cleaned.contains("pixel.gif"))
        #expect(!cleaned.contains("/track/open"))
        #expect(cleaned.contains("https://cdn.example.com/photo.jpg"))
        #expect(TrackingImages.containsRemoteImage(in: cleaned))
    }

    @Test("HTML wrapper enforces strict CSP blocking scripts and remote images by default")
    func enforcesStrictCSP() {
        let html = #"<p>Hi</p><img src="https://cdn.example.com/banner.png" width="300">"#
        let blocked = MailHTMLDocument.wrap(html: html, blocksRemoteContent: true, baseFontSize: 17)
        #expect(blocked.contains("default-src 'none'; img-src data: cid:;"))
        #expect(!blocked.contains("script-src"))

        let allowed = MailHTMLDocument.wrap(html: html, blocksRemoteContent: false, baseFontSize: 17)
        #expect(allowed.contains("img-src https: http: data: cid:;"))
    }

    @Test("Only http, https, and mailto links are externally openable")
    func externalLinkAllowlist() {
        #expect(MailHTMLDocument.isExternallyOpenable(URL(string: "https://cookie.example")!))
        #expect(MailHTMLDocument.isExternallyOpenable(URL(string: "mailto:hi@cookie.example")!))
        #expect(!MailHTMLDocument.isExternallyOpenable(URL(string: "javascript:alert(1)")!))
        #expect(!MailHTMLDocument.isExternallyOpenable(URL(string: "file:///etc/passwd")!))
    }

    @Test("Key points extractor returns up to four clean bullet points")
    func extractsKeyPoints() {
        let summary = """
        - Only 3 billable days are logged, and approval is pending.
        - The IntelStack portal shows no submission.
        - Submit by 31 December and resolve approval by 6 January to avoid delayed pay.
        - Fourth point.
        - Fifth point should be omitted.
        """

        let points = KeyPointsExtractor.extract(summary: summary, preview: nil, bodyText: nil)
        #expect(points.count == 4)
        #expect(points[0] == "Only 3 billable days are logged, and approval is pending.")
        #expect(points[1] == "The IntelStack portal shows no submission.")
    }
}
