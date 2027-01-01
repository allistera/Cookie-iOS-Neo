import OSLog
import SwiftUI
import UIKit
import WebKit

/// Locked-down WKWebView for untrusted email HTML:
/// - JavaScript is disabled on every load.
/// - Tracking pixels are stripped before rendering even when images are allowed.
/// - Remote http(s) subresources are blocked by both CSP and a WKContentRuleList
///   until the user explicitly taps "Load images".
/// - Uses a non-persistent data store (no cookies or cache kept between messages).
/// - External http/https/mailto links open in the system; in-place navigation is blocked.
struct EmailBodyWebView: UIViewRepresentable {
    let html: String
    let blocksRemoteContent: Bool
    @Binding var measuredHeight: CGFloat

    @ScaledMetric(relativeTo: .body) private var bodyFontSize: CGFloat = 17

    func makeCoordinator() -> Coordinator {
        Coordinator(measuredHeight: $measuredHeight)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.suppressesIncrementalRendering = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.load(
            html: html,
            blocksRemoteContent: blocksRemoteContent,
            baseFontSize: bodyFontSize,
            in: webView
        )
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.teardown(webView)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private static let logger = Logger(subsystem: "com.cookie.ios", category: "email-body")
        private static let ruleListIdentifier = "cookie.block-remote-subresources.v1"

        private var measuredHeight: Binding<CGFloat>
        private var lastRenderedKey: RenderKey?
        private var loadTask: Task<Void, Never>?
        private var heightSettleTask: Task<Void, Never>?
        private var contentSizeObservation: NSKeyValueObservation?

        private struct RenderKey: Equatable {
            let html: String
            let blocksRemoteContent: Bool
            let baseFontSize: Int
        }

        init(measuredHeight: Binding<CGFloat>) {
            self.measuredHeight = measuredHeight
        }

        func attachObservation(to webView: WKWebView) {
            guard contentSizeObservation == nil else { return }
            contentSizeObservation = webView.scrollView.observe(\.contentSize, options: [.new]) {
                [weak self] _, change in
                guard let height = change.newValue?.height, height.isFinite, height > 0 else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if abs(height - self.measuredHeight.wrappedValue) > 1 {
                        self.measuredHeight.wrappedValue = height
                    }
                }
            }
        }

        func load(
            html: String,
            blocksRemoteContent: Bool,
            baseFontSize: CGFloat,
            in webView: WKWebView
        ) {
            attachObservation(to: webView)
            let key = RenderKey(
                html: html,
                blocksRemoteContent: blocksRemoteContent,
                baseFontSize: Int(baseFontSize.rounded())
            )
            guard key != lastRenderedKey else { return }
            lastRenderedKey = key

            loadTask?.cancel()
            heightSettleTask?.cancel()
            loadTask = Task { @MainActor [weak webView] in
                guard let webView else { return }
                let controller = webView.configuration.userContentController
                controller.removeAllContentRuleLists()

                if blocksRemoteContent {
                    if let ruleList = await Self.compileBlockRuleList() {
                        guard !Task.isCancelled else { return }
                        controller.add(ruleList)
                    }
                }

                guard !Task.isCancelled else { return }
                let wrapped = MailHTMLDocument.wrapPrepared(
                    html: html,
                    blocksRemoteContent: blocksRemoteContent,
                    baseFontSize: Double(baseFontSize)
                )
                webView.loadHTMLString(wrapped, baseURL: MailHTMLDocument.baseURL)
            }
        }

        func teardown(_ webView: WKWebView) {
            loadTask?.cancel()
            loadTask = nil
            heightSettleTask?.cancel()
            heightSettleTask = nil
            contentSizeObservation?.invalidate()
            contentSizeObservation = nil
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.configuration.userContentController.removeAllContentRuleLists()
        }

        private static func compileBlockRuleList() async -> WKContentRuleList? {
            do {
                return try await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: ruleListIdentifier,
                    encodedContentRuleList: MailHTMLDocument.blockRemoteSubresourcesRuleJSON
                )
            } catch {
                logger.error(
                    "Content rule list compilation failed: \(String(describing: type(of: error)), privacy: .public)")
                return nil
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            webView.layoutIfNeeded()
            let contentHeight = webView.scrollView.contentSize.height
            if contentHeight > 0 {
                measuredHeight.wrappedValue = contentHeight
            }
            heightSettleTask?.cancel()
            heightSettleTask = Task { @MainActor [weak self, weak webView] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self, let webView else { return }
                let settled = webView.scrollView.contentSize.height
                if settled > 0, abs(settled - self.measuredHeight.wrappedValue) > 1 {
                    self.measuredHeight.wrappedValue = settled
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            if navigationAction.navigationType == .linkActivated,
                let url = navigationAction.request.url,
                MailHTMLDocument.isExternallyOpenable(url)
            {
                await UIApplication.shared.open(url)
                return .cancel
            }

            if navigationAction.targetFrame?.isMainFrame == true,
                let url = navigationAction.request.url,
                url == MailHTMLDocument.baseURL || url.absoluteString == "about:blank"
            {
                return .allow
            }

            return .cancel
        }
    }
}
