import Foundation

struct MailPreparedBody {
    let html: String
    let isHTML: Bool
}

enum MailBodyPreparation {
    /// The CSS custom property holding the page's side margin, which the reader updates when it zooms.
    static let gutterProperty = "--mist-gutter"
    static let quoteVisibility = "html:not(.mist-show-quotes) .mist-quote{display:none!important}"
    /// Run in Mist's client world against the parsed document, including any markup WebKit repaired.
    static let markQuotes = #"""
        const body = document.body;
        const containers = '.mist-quote, .gmail_quote_container, .gmail_quote, #appendonsend, ' +
            '#mail-editor-reference-message-container, .yahoo_quoted, .protonmail_quote, .zmail_extra';
        const from = /^(?:From|De|Von|Da|发件人|寄件者|差出人)\s*[:：]/i;
        const separator = /^(?:-----Original Message-----|-------- Original message --------)/i;
        let start = null;
        for (const element of body.querySelectorAll('*')) {
            if (start?.contains(element)) continue;
            const previous = element.previousElementSibling;
            let candidate = null;
            if (element.matches(containers)) {
                candidate = element;
            } else if (element.matches('blockquote[type="cite" i]')) {
                const text = previous?.textContent.trim() ?? '';
                const isAttribution = previous?.classList.contains('moz-cite-prefix') || (text.length < 300 && text.endsWith(':'));
                candidate = isAttribution ? previous : element;
            } else if (element.id === 'divRplyFwdMsg') {
                candidate = previous?.matches('hr') ? previous : element;
            } else if (element.matches('div[style]') && /border-top/i.test(element.getAttribute('style')) &&
                       from.test(element.textContent.trimStart())) {
                candidate = element;
            } else if (separator.test(element.textContent.trimStart())) {
                const display = getComputedStyle(element).display;
                if (display !== 'inline' && display !== 'none' && display !== 'contents') candidate = element;
            }
            if (candidate && (!start || candidate.compareDocumentPosition(start) & Node.DOCUMENT_POSITION_FOLLOWING)) start = candidate;
        }
        if (!start) return { marked: false, visibleBefore: false };

        let visibleBefore = false;
        const textNodes = document.createTreeWalker(body, NodeFilter.SHOW_TEXT);
        const range = document.createRange();
        while (textNodes.nextNode()) {
            const text = textNodes.currentNode;
            if (!(text.compareDocumentPosition(start) & Node.DOCUMENT_POSITION_FOLLOWING)) break;
            if (!text.data.trim() || text.parentElement.closest('script, style, template')) continue;
            if (getComputedStyle(text.parentElement).visibility !== 'visible') continue;
            if (text.parentElement.checkVisibility?.({ opacityProperty: true }) === false &&
                getComputedStyle(text.parentElement).display !== 'contents') continue;
            range.selectNodeContents(text);
            if (Array.from(range.getClientRects()).some(rect => rect.width > 0 && rect.height > 0)) {
                visibleBefore = true;
                break;
            }
        }

        function mark(node) {
            if (node.nodeType === Node.ELEMENT_NODE) {
                node.classList.add('mist-quote');
            } else if (node.nodeType === Node.TEXT_NODE && node.data.trim()) {
                const span = document.createElement('span');
                span.className = 'mist-quote';
                node.before(span);
                span.append(node);
            }
        }

        document.documentElement.classList.toggle('mist-show-quotes', showQuotes || !visibleBefore);
        mark(start);
        for (let level = start; level !== body; level = level.parentElement) {
            for (let sibling = level.nextSibling; sibling;) {
                const next = sibling.nextSibling;
                mark(sibling);
                sibling = next;
            }
        }
        return { marked: true, visibleBefore };
        """#
    /// The reader insets the web view's left side to the header's text edge, so the body has no left margin of
    /// its own, but its right side reaches the pane's edge: the body pads its right side by `gutter` CSS pixels,
    /// where the overlay scroll bar draws.
    ///
    /// With `dark`, HTML shows on the reader's card (the web view draws no background of its own): a message that
    /// declares dark-mode support keeps its own dark styles, and any other gets WebKit's color filter, which
    /// inverts the lightness of its text, background and border colors but leaves images alone.
    static func prepare(html: String?, text: String?, messageID: UUID, textColor: String = "#222222", background: String = "#ffffff", dark: Bool = false, gutter: CGFloat = 20) -> MailPreparedBody {
        let isHTML = html != nil
        let source: String
        if let html { source = rewriteCIDs(html, messageID: messageID) }
        else { source = "<div class=\"plain\">" + plainBody(text ?? "") + "</div>" }
        // Remote images, styles and fonts load; scripts, frames, forms and other schemes don't.
        let csp = "default-src 'none'; img-src data: mist-mail-cid: http: https:; style-src 'unsafe-inline' http: https:; font-src data: http: https:; script-src 'none'; frame-src 'none'; object-src 'none'; connect-src 'none'; form-action 'none'; base-uri 'none'"
        // Important, so a message's own CSS can't put its text under the scroll bar.
        let padding = "\(gutterProperty):\(cssPixels(gutter));padding:0 var(\(gutterProperty)) 0 0!important"
        let ownDarkStyles = dark && html.map(declaresDarkMode) == true
        let style: String
        if !isHTML { style = "html{background:\(background);color:\(textColor);\(padding)}body{margin:20px 0}.plain{white-space:pre-wrap;overflow-wrap:anywhere;font:14px -apple-system}a{color:inherit}" }
        else {
            let root = ownDarkStyles ? "color-scheme:dark;background:transparent;color:\(textColor)"
                : dark ? "-apple-color-filter:apple-invert-lightness();background:transparent;color:black" : "background:white;color:black"
            style = "html{\(root);\(padding)}body{margin:20px 0;overflow-wrap:anywhere}img{max-width:100%;height:auto}"
        }
        return .init(html: "<!doctype html><html><head><meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"\(csp)\"><meta name=\"viewport\" content=\"width=device-width\"><style>\(style)\(quoteVisibility)</style></head><body>\(source)</body></html>", isHTML: isHTML)
    }

    static func canHideQuotes(subject: String) -> Bool {
        subject.range(of: #"^\s*(?:Fwd|Fw|TR|WG|RV|I|转发|轉寄)\s*[:：]"#, options: [.regularExpression, .caseInsensitive]) == nil
    }

    private static func plainBody(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        var previous: Int?
        for (index, line) in trimmed.enumerated() where !line.isEmpty {
            let lower = line.lowercased()
            var start: Int?
            if line.hasPrefix(">") {
                start = previous.flatMap { trimmed[$0].hasSuffix(":") ? $0 : nil } ?? index
            } else if lower == "-----original message-----" || lower == "-------- original message --------" {
                start = index
            } else if lower.hasPrefix("from:"), trimmed.dropFirst(index + 1).prefix(4).contains(where: {
                let header = $0.lowercased()
                return header.hasPrefix("sent:") || header.hasPrefix("date:")
            }) {
                start = index
            }
            if let start {
                let before = linkify(lines.prefix(start).joined(separator: "\n"))
                let quote = linkify(lines.dropFirst(start).joined(separator: "\n"))
                return before + "<div class=\"mist-quote\">" + quote + "</div>"
            }
            previous = index
        }
        return linkify(normalized)
    }
    /// A `prefers-color-scheme: dark` query, or a `color-scheme` (`supported-color-schemes`) declaration naming dark.
    static func declaresDarkMode(_ html: String) -> Bool {
        html.range(of: "prefers-color-scheme\\s*:\\s*dark|color-schemes?\\b[^;>}]*\\bdark\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func cssPixels(_ value: CGFloat) -> String {
        var number = String(format: "%.3f", Double(value))
        while number.hasSuffix("0") { number.removeLast() }
        if number.hasSuffix(".") { number.removeLast() }
        return number + "px"
    }
    static func cidURL(messageID: UUID, cid: String) -> URL? {
        var components = URLComponents(); components.scheme = "mist-mail-cid"; components.host = messageID.uuidString.lowercased(); components.path = "/" + normalizedCID(cid)
        return components.url
    }
    static func normalizedCID(_ cid: String) -> String { (cid.removingPercentEncoding ?? cid).trimmingCharacters(in: CharacterSet(charactersIn: "<>")) }
    static func rewriteCIDs(_ html: String, messageID: UUID) -> String {
        guard let regex = try? NSRegularExpression(pattern: "cid:([^\\s\"'<>]+)", options: .caseInsensitive) else { return html }
        var value = html
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            guard let range = Range(match.range, in: value), let cidRange = Range(match.range(at: 1), in: html), let url = cidURL(messageID: messageID, cid: String(html[cidRange])) else { continue }
            value.replaceSubrange(range, with: MistAppPlaceholder.escape(url.absoluteString))
        }
        return value
    }
    static func linkify(_ text: String) -> String {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return MistAppPlaceholder.escape(text) }
        var output = "", start = text.startIndex
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
            output += MistAppPlaceholder.escape(String(text[start..<range.lowerBound]))
            output += "<a href=\"\(MistAppPlaceholder.escape(url.absoluteString))\">\(MistAppPlaceholder.escape(String(text[range])))</a>"
            start = range.upperBound
        }
        return output + MistAppPlaceholder.escape(String(text[start...]))
    }
}
