import AppKit
import WebKit
import UniformTypeIdentifiers

final class MailCIDSchemeHandler: NSObject, WKURLSchemeHandler {
    var files: [UUID: [String: URL]] = [:]
    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let host = url.host, let id = UUID(uuidString: host),
              let file = files[id]?[MailBodyPreparation.normalizedCID(String(url.path.dropFirst()))], file.isFileURL else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        do {
            let data = try Data(contentsOf: file)
            let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            urlSchemeTask.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
            urlSchemeTask.didReceive(data); urlSchemeTask.didFinish()
        } catch { urlSchemeTask.didFailWithError(error) }
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}

extension WKWebView {
    /// Whether this WebKit has the private color filter `-apple-color-filter` needs (Apple Mail darkens mail
    /// with it) and lets a web view stop drawing its own white background. Without them mail stays on white.
    static var mailDarkModeFilterAvailable: Bool {
        WKPreferences.instancesRespond(to: NSSelectorFromString("_setColorFilterEnabled:")) && instancesRespond(to: NSSelectorFromString("_setDrawsBackground:"))
    }
    /// Turns both on, returning `mailDarkModeFilterAvailable`. Call it after init: a preference set on the
    /// configuration before init is dropped.
    func enableMailDarkModeFilter() -> Bool {
        guard Self.mailDarkModeFilterAvailable else { return false }
        configuration.preferences.setValue(true, forKey: "colorFilterEnabled"); setValue(false, forKey: "drawsBackground")
        return true
    }
}

final class MailBodyWebView: WKWebView {
    static let heightHandler = "mistMailBodyHeight"
    // scrollHeight is at least the height of the viewport. Measure the body as well so a
    // document that shrinks can request a shorter viewport.
    static let observeHeight = """
        const root = document.documentElement;
        const body = document.body;
        const reportHeight = () => {
            const rect = body.getBoundingClientRect();
            const bottom = parseFloat(getComputedStyle(body).marginBottom) || 0;
            const naturalHeight = Math.max(rect.bottom, rect.top + body.scrollHeight) + window.scrollY + bottom;
            const overflowHeight = root.scrollHeight > root.clientHeight ? root.scrollHeight : 0;
            window.webkit.messageHandlers.\(heightHandler).postMessage(Math.ceil(Math.max(naturalHeight, overflowHeight)));
        };
        const observer = new ResizeObserver(reportHeight);
        observer.observe(root);
        observer.observe(body);
        document.addEventListener("load", reportHeight, true);
        reportHeight();
        """

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX), let scroll = enclosingScrollView {
            scroll.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    /// WebKit constructs the menu in an internal child view; willOpenMenu reaches this view too.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // Not WebKit's own Open Link: it navigates the message in place, which the reader cancels.
        let allowed = ["WKMenuItemIdentifierCopy", "WKMenuItemIdentifierCopyLink", "WKMenuItemIdentifierOpenLinkInNewWindow", "WKMenuItemIdentifierLookUp"]
        for item in menu.items {
            let identifier = item.identifier?.rawValue ?? ""
            if identifier == "WKMenuItemIdentifierOpenLinkInNewWindow" { item.title = MailStrings.openLink }
            if !allowed.contains(identifier) { menu.removeItem(item) }
        }
    }
}

/// WebKit retains its script handlers. The card removes this registration when detached.
final class MailBodyHeightHandler: NSObject, WKScriptMessageHandler {
    weak var card: MailReaderCard?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let height = message.body as? Double else { return }
        card?.setBodyHeight(height)
    }
}
