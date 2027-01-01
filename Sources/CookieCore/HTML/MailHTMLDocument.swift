import Foundation

public enum MailHTMLDocument {
    public static let baseURL = URL(string: "about:blank")!

    /// Content-blocking rule list JSON for WKContentRuleListStore that blocks
    /// all remote http(s) subresources (images, stylesheets, fonts, media, XHR).
    public static let blockRemoteSubresourcesRuleJSON = """
        [
          {
            "trigger": {
              "url-filter": "^https?://",
              "load-type": ["third-party", "first-party"]
            },
            "action": {
              "type": "block"
            }
          }
        ]
        """

    /// Wraps untrusted email HTML with strict CSP (blocking scripts always, and
    /// blocking remote images/styles/fonts unless explicitly enabled), system font
    /// stack, Dynamic Type base size, and light/dark adaptation.
    public static func wrap(
        html: String,
        blocksRemoteContent: Bool,
        baseFontSize: Double
    ) -> String {
        wrapPrepared(
            html: TrackingImages.removingTrackers(from: html),
            blocksRemoteContent: blocksRemoteContent, baseFontSize: baseFontSize)
    }

    static func wrapPrepared(html trackerFree: String, blocksRemoteContent: Bool, baseFontSize: Double) -> String {
        let clampedSize = baseFontSize.isFinite ? min(max(baseFontSize, 13), 68) : 17
        let csp: String =
            if blocksRemoteContent {
                "default-src 'none'; img-src data: cid:; style-src 'unsafe-inline'; font-src data:;"
            } else {
                "default-src 'none'; img-src https: http: data: cid:; style-src 'unsafe-inline' https: http:; font-src data: https: http:;"
            }

        return """
            <!DOCTYPE html><html><head><meta charset="utf-8">\
            <meta name="viewport" content="width=device-width, initial-scale=1">\
            <meta http-equiv="Content-Security-Policy" content="\(csp)">\
            <style>\
            :root { color-scheme: light dark; }\
            body { margin: 0; padding: 0; background: transparent;\
              font-family: -apple-system, BlinkMacSystemFont, sans-serif;\
              font-size: \(clampedSize)px; line-height: 1.55;\
              -webkit-text-size-adjust: 100%;\
              word-wrap: break-word; overflow-wrap: break-word;\
              color: #0E271D; }\
            @media (prefers-color-scheme: dark) {\
              body { color: #E7F0EA; }\
              a { color: #5FD3A3; }\
            }\
            img, video { max-width: 100%; height: auto; }\
            table { max-width: 100%; }\
            pre { white-space: pre-wrap; }\
            </style></head><body>\(trackerFree)</body></html>
            """
    }

    public static func isExternallyOpenable(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https", "mailto": true
        default: false
        }
    }
}
