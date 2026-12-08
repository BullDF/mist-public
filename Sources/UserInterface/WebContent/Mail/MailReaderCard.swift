import AppKit
import MistMailCore
import UniformTypeIdentifiers
import WebKit

@MainActor
final class MailReaderCard: NSView, WKNavigationDelegate, WKUIDelegate {
    private static let textEdge: CGFloat = 24
    let webView: MailBodyWebView
    let timestamp = NSTextField.mistWrappingLabel(style: .secondary, selectable: true)
    private(set) var message: MailMessageSummary
    private(set) var bodyReady = false
    private(set) var layoutSettled = false
    private let scheme: MailCIDSchemeHandler
    private weak var reader: MailReaderViewController?
    private let background = MistCardView(style: .content)
    private let sender = NSTextField.mistWrappingLabel(style: .headline, selectable: true)
    private let recipients = NSTextField.mistWrappingLabel(style: .secondary, selectable: true)
    private let copied = NSTextField.mistWrappingLabel(style: .secondary, selectable: true)
    private let attachments = MailAttachmentCardsView(insets: .init(top: 0, left: textEdge, bottom: 14, right: textEdge))
    private let placeholder = MistPlaceholderView()
    private let loadingRow = NSStackView()
    let quoteButton = MistButton(symbol: "ellipsis", title: MailStrings.showQuotedText, size: .regular)
    private let headerTop = NSStackView(), replyButtons = NSStackView()
    private let quoteRow = NSStackView()
    private var scope: Set<UUID> = []
    private var detail: MailMessageDetail?
    private var loadTask: Task<Void, Never>?
    private var navigation: WKNavigation?
    private var allowsInitialNavigation = false
    private var heightConstraint: NSLayoutConstraint!
    private var naturalHeight: CGFloat?
    private var showingQuotes = false
    private let adaptsToDarkMode: Bool

    init(message: MailMessageSummary, scope: Set<UUID>, reader: MailReaderViewController, scheme: MailCIDSchemeHandler) {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(scheme, forURLScheme: "mist-mail-cid")
        let handler = MailBodyHeightHandler()
        configuration.userContentController.add(handler, contentWorld: .defaultClient, name: MailBodyWebView.heightHandler)
        webView = MailBodyWebView(frame: .zero, configuration: configuration)
        adaptsToDarkMode = webView.enableMailDarkModeFilter()
        self.message = message
        self.reader = reader
        self.scheme = scheme
        super.init(frame: .zero)
        handler.card = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.pageZoom = reader.zoom
        configure()
        update(message, scope: scope)
        load()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure() {
        let buttons = replyButtons
        buttons.spacing = 4
        for (symbol, title, kind) in MailReaderViewController.replyActions {
            let button = MistButton(symbol: symbol, title: title, size: .regular)
            button.onClick = { [weak self] in
                guard let self else { return }
                reader?.compose(kind, to: message)
            }
            buttons.addArrangedSubview(button)
        }
        let top = headerTop
        top.setViews([sender], in: .leading)
        top.setViews([buttons], in: .trailing)
        top.alignment = .top
        top.spacing = 8
        buttons.setContentCompressionResistancePriority(.required, for: .horizontal)
        sender.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = Header(views: [top, recipients, copied, timestamp])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 4
        header.edgeInsets = .init(top: 22, left: Self.textEdge, bottom: 14, right: Self.textEdge)
        header.onMenu = { [weak self] in
            guard let self, let reader else { return nil }
            return MailMessageMenus.menu(for: message, model: reader.model)
        }
        loadingRow.addArrangedSubview(placeholder)
        loadingRow.edgeInsets = .init(top: 0, left: Self.textEdge, bottom: 14, right: Self.textEdge)
        placeholder.action.onClick = { [weak self] in self?.load() }

        let body = NSView()
        body.addSubview(webView)
        webView.translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = webView.heightAnchor.constraint(equalToConstant: 1)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        quoteRow.addArrangedSubview(quoteButton)
        quoteRow.addArrangedSubview(spacer)
        quoteRow.edgeInsets = .init(top: 8, left: Self.textEdge, bottom: 12, right: Self.textEdge)
        quoteButton.onClick = { [weak self] in self?.toggleQuotes() }
        let stack = NSStackView(views: [header, attachments, loadingRow, body, quoteRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        addSubview(background); background.translatesAutoresizingMaskIntoConstraints = false
        background.contentView.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        let inset = 2 * Self.textEdge
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: leadingAnchor), background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.topAnchor.constraint(equalTo: topAnchor), background.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: background.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.contentView.topAnchor), stack.bottomAnchor.constraint(equalTo: background.contentView.bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor), top.widthAnchor.constraint(equalTo: header.widthAnchor, constant: -inset),
            // Gravity areas alone left some cards' buttons right after the sender.
            buttons.trailingAnchor.constraint(equalTo: top.trailingAnchor),
            recipients.widthAnchor.constraint(equalTo: top.widthAnchor), copied.widthAnchor.constraint(equalTo: top.widthAnchor),
            timestamp.widthAnchor.constraint(equalTo: top.widthAnchor), attachments.widthAnchor.constraint(equalTo: stack.widthAnchor),
            loadingRow.widthAnchor.constraint(equalTo: stack.widthAnchor), body.widthAnchor.constraint(equalTo: stack.widthAnchor),
            quoteRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            webView.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: Self.textEdge),
            webView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            webView.topAnchor.constraint(equalTo: body.topAnchor), webView.bottomAnchor.constraint(equalTo: body.bottomAnchor), heightConstraint
        ])
        attachments.isHidden = true
        quoteRow.isHidden = true
        webView.isHidden = true
    }

    override func layout() {
        super.layout()
        // Wrap widths come from the header row, whose width is pinned, never from a label's own frame: the
        // sender sits beside the buttons at its text's width, so wrapping to its frame narrowed it every pass,
        // and AppKit threw on the endless constraint updates.
        let row = headerTop.frame.width
        guard row > 0 else { return }
        let widths = [(sender, max(0, row - replyButtons.fittingSize.width - headerTop.spacing)), (recipients, row), (copied, row), (timestamp, row)]
        for (label, width) in widths where abs(label.preferredMaxLayoutWidth - width) > 0.5 {
            label.preferredMaxLayoutWidth = width
        }
    }

    func update(_ message: MailMessageSummary, scope: Set<UUID>) {
        self.message = message
        self.scope = scope
        updateHeader()
    }

    private func updateHeader() {
        guard let reader else { return }
        sender.stringValue = (detail?.headers.from ?? message.sender).map { address in
            address.name.map { "\($0) <\(address.email)>" } ?? address.email
        }.joined(separator: ", ")
        recipients.stringValue = String(format: MailStrings.to, MailPresentation.addresses(detail?.headers.to ?? message.recipients ?? []))
        let cc = detail?.headers.cc ?? []
        copied.stringValue = String(format: MailStrings.cc, MailPresentation.addresses(cc))
        copied.isHidden = cc.isEmpty
        let state = reader.model.state
        var labels = [DateFormatter.localizedString(from: message.date, dateStyle: .full, timeStyle: .short)]
        if let account = state.accounts.first(where: { $0.id == message.accountID }) { labels.append(account.config.displayName) }
        if !scope.contains(message.mailboxID), let mailbox = state.mailboxes.first(where: { $0.id == message.mailboxID }) {
            labels.append(MailPresentation.mailboxName(mailbox))
        }
        timestamp.stringValue = labels.joined(separator: " · ")
    }

    private func load() {
        guard let source = reader?.model.source else { return }
        if detail != nil { renderBody(); return }
        loadTask?.cancel()
        layoutSettled = false
        loadingRow.isHidden = false
        placeholder.show(message: "", loading: true)
        let id = message.id
        loadTask = Task { [weak self] in
            do {
                let detail = try await source.detail(id)
                guard let self, !Task.isCancelled else { return }
                self.detail = detail
                updateHeader()
                updateAttachments(detail.attachments)
                renderBody()
            } catch {
                guard let self, !Task.isCancelled else { return }
                showRetry()
            }
        }
    }

    private func updateAttachments(_ values: [MailAttachment]) {
        attachments.setCards(values.map { attachment in
            let filename = attachment.part.filename ?? MailStrings.attachment
            let type = UTType(filenameExtension: URL(fileURLWithPath: filename).pathExtension).flatMap { $0.isDynamic ? nil : $0 } ?? UTType(mimeType: attachment.part.mimeType)
            let card = MistAttachmentFileCard(icon: NSWorkspace.shared.icon(for: type ?? .data), name: filename, kind: type?.localizedDescription,
                size: ByteCountFormatter.string(fromByteCount: Int64(attachment.part.decodedSize), countStyle: .file),
                onOpen: { [weak self] in self?.openAttachment(attachment, mode: .preview) },
                corner: .download(MailStrings.downloadAttachment) { [weak self] in self?.openAttachment(attachment, mode: .download) })
            card.contextMenu = { [weak self] in
                let menu = NSMenu()
                menu.addItem(MailMenuItem(MailStrings.openAttachment) { self?.openAttachment(attachment, mode: .open) })
                menu.addItem(MailMenuItem(MailStrings.saveAttachment) { self?.openAttachment(attachment, mode: .save) })
                return menu
            }
            return card
        })
        attachments.isHidden = values.isEmpty
    }

    private func openAttachment(_ attachment: MailAttachment, mode: MailReaderViewController.AttachmentMode) {
        reader?.openAttachment(attachment, mode: mode, sender: webView)
    }

    private var gutter: CGFloat { Self.textEdge / webView.pageZoom }
    func setZoom(_ zoom: CGFloat) {
        webView.pageZoom = zoom
        if let naturalHeight, bodyReady { setBodyHeight(naturalHeight) }
        applyGutter()
    }

    func renderBody() {
        guard let detail, let view = reader?.view else { return }
        let theme = view.themeStateProvider.currentTheme, appearance = view.currentAppearance
        scheme.files[message.id] = Dictionary(detail.inlineFiles.map { (MailBodyPreparation.normalizedCID($0.key), $0.value) },
                                              uniquingKeysWith: { first, _ in first })
        let prepared = MailBodyPreparation.prepare(html: detail.html, text: detail.plainText, messageID: message.id,
            textColor: theme.color(for: .textPrimary, appearance: appearance).mailCSS,
            background: ThemedColor.mistCardFill.resolve(theme: theme, appearance: appearance).mailCSS,
            dark: adaptsToDarkMode && appearance == .dark, gutter: gutter)
        webView.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        webView.stopLoading()
        bodyReady = false
        allowsInitialNavigation = true
        webView.isHidden = false
        navigation = webView.loadHTMLString(prepared.html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if allowsInitialNavigation, action.navigationType == .other, action.request.url?.absoluteString == "about:blank" {
            allowsInitialNavigation = false; decisionHandler(.allow); return
        }
        if action.navigationType == .linkActivated, let url = action.request.url { reader?.activateLink(url, accountID: message.accountID) }
        decisionHandler(.cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { reader?.activateLink(url, accountID: message.accountID) }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === self.navigation else { return }
        applyGutter()
        Task { [weak self] in
            guard let self else { return }
            let canHide = MailBodyPreparation.canHideQuotes(subject: message.subject)
            let result = try? await webView.callAsyncJavaScript(MailBodyPreparation.markQuotes,
                arguments: ["showQuotes": showingQuotes || !canHide], in: nil, contentWorld: .defaultClient)
            guard navigation === self.navigation else { return }
            let quotes = result as? [String: Bool]
            quoteRow.isHidden = !canHide || quotes?["marked"] != true || quotes?["visibleBefore"] != true
            do {
                _ = try await webView.callAsyncJavaScript(MailBodyWebView.observeHeight, arguments: [:], in: nil, contentWorld: .defaultClient)
            } catch {
                if navigation === self.navigation { showRetry() }
            }
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation === self.navigation { showRetry() }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if navigation === self.navigation { showRetry() }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { showRetry() }

    private func applyGutter() {
        webView.evaluateJavaScript("document.documentElement.style.setProperty('\(MailBodyPreparation.gutterProperty)', '\(MailBodyPreparation.cssPixels(gutter))')", in: nil, in: .defaultClient)
    }
    private func toggleQuotes() {
        showingQuotes.toggle()
        let label = showingQuotes ? MailStrings.hideQuotedText : MailStrings.showQuotedText
        quoteButton.setCustomTooltip(label)
        quoteButton.setAccessibilityLabel(label)
        webView.evaluateJavaScript("document.documentElement.classList.toggle('mist-show-quotes', \(showingQuotes))", in: nil, in: .defaultClient)
    }
    func setBodyHeight(_ height: CGFloat) {
        guard height.isFinite, height >= 0, !webView.isHidden else { return }
        naturalHeight = height
        bodyReady = true
        layoutSettled = true
        placeholder.show(message: "")
        loadingRow.isHidden = true
        let points = max(1, ceil(height * webView.pageZoom))
        if heightConstraint.constant != points {
            heightConstraint.constant = points
            reader?.cardLayoutChanged()
        }
    }
    private func showRetry() {
        webView.isHidden = true
        heightConstraint.constant = 1
        bodyReady = false
        quoteRow.isHidden = true
        layoutSettled = true
        loadingRow.isHidden = false
        placeholder.show(message: MailStrings.loadFailed, actionTitle: MailStrings.retry)
        reader?.cardLayoutChanged()
    }

    func detach() {
        loadTask?.cancel()
        navigation = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: MailBodyWebView.heightHandler, contentWorld: .defaultClient)
        scheme.files[message.id] = nil
        reader = nil
    }

    private final class Header: NSStackView {
        var onMenu: (() -> NSMenu?)?
        override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }
    }
}

private extension NSColor {
    var mailCSS: String {
        let color = usingColorSpace(.deviceRGB) ?? .black
        return String(format: "#%02x%02x%02x", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
    }
}
