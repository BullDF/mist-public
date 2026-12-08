import AppKit
import Combine
import MistMailCore
import Quartz
import WebKit

final class MailReaderViewController: NSViewController, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static var replyActions: [(String, String, MailReplyKind)] {
        [("arrowshape.turn.up.left", MailStrings.reply, .reply),
         ("arrowshape.turn.up.left.2", MailStrings.replyAll, .replyAll),
         ("arrowshape.turn.up.right", MailStrings.forward, .forward)]
    }

    let model: MailPageModel
    var openLink: ((URL) -> Void)?
    let scrollView = NSScrollView()
    private(set) var cards: [MailReaderCard] = []
    private let scheme = MailCIDSchemeHandler()
    private let document = DocumentView()
    private let stack = NSStackView()
    private let subject = NSTextField.mistWrappingLabel(style: .cardTitle, selectable: true)
    private let toolbar = NSStackView.mistToolbar([])
    private let placeholder = MistPlaceholderView()
    private let findBar = NativeFindBar()
    private var conversation: MailConversation?
    private var scope: [UUID] = []
    private var requestedFocus: UUID?
    private var pendingFocus: UUID?
    private var openedMemberIDs: Set<UUID> = []
    private var membershipTask: Task<Void, Never>?
    private var lookupTask: Task<Void, Never>?
    private var changes: AnyCancellable?
    private var findTask: Task<Void, Never>?
    private var findQuery = ""
    private var findCard: MailReaderCard?
    private var previewFile: URL?
    private(set) var zoom: CGFloat = 1 { didSet { cards.forEach { $0.setZoom(zoom) } } }

    init(model: MailPageModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { membershipTask?.cancel(); lookupTask?.cancel(); findTask?.cancel() }

    override func loadView() {
        view = AgentChatBackgroundView()
        view.themeChanged = { [weak self] in self?.cards.forEach { $0.renderBody() } }
        view.addSubview(toolbar); toolbar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView); scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = .init(top: 12, left: 16, bottom: 16, right: 16)
        let subjectRow = NSView()
        subjectRow.addSubview(subject); subject.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(subjectRow)
        document.onLayout = { [weak self] in
            guard let self, subject.frame.width > 0, subject.preferredMaxLayoutWidth != subject.frame.width else { return }
            subject.preferredMaxLayoutWidth = subject.frame.width
        }

        view.addSubview(placeholder); placeholder.translatesAutoresizingMaskIntoConstraints = false
        placeholder.action.onClick = { [weak self] in self?.refreshMembers() }
        placeholder.show(message: MailStrings.noSelection)
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            toolbar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            toolbar.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            scrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor), scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor), scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            document.topAnchor.constraint(equalTo: clip.topAnchor), document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor), stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor), stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            subjectRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            subject.leadingAnchor.constraint(equalTo: subjectRow.leadingAnchor, constant: 24),
            subject.trailingAnchor.constraint(equalTo: subjectRow.trailingAnchor, constant: -24),
            subject.topAnchor.constraint(equalTo: subjectRow.topAnchor), subject.bottomAnchor.constraint(equalTo: subjectRow.bottomAnchor),
            placeholder.centerXAnchor.constraint(equalTo: view.centerXAnchor), placeholder.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            placeholder.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40)
        ])
        toolbar.isHidden = true
        scrollView.isHidden = true
        findBar.install(in: view, top: 8, trailing: 12)
        findBar.onQueryChange = { [weak self] _ in self?.find(forward: true) }
        findBar.onStep = { [weak self] in self?.find(forward: $0) }
        findBar.onClose = { [weak self] in self?.closeFind() }
        changes = model.messagesChanged.sink { [weak self] in self?.refreshMembers() }
    }

    func show(_ conversation: MailConversation?, scope: [UUID], focus: UUID?) {
        _ = view
        let opening = conversation?.key != self.conversation?.key || scope != self.scope
        let rowChanged = conversation != self.conversation
        let anchorChanged = conversation?.latest.id != self.conversation?.latest.id
        self.conversation = conversation
        self.scope = scope
        if opening {
            closeFind()
            membershipTask?.cancel()
            lookupTask?.cancel()
            openedMemberIDs.removeAll()
            for card in cards { remove(card) }
            cards = []
            requestedFocus = focus
            pendingFocus = focus
            scroll(to: .zero)
            toolbar.isHidden = conversation == nil
            scrollView.isHidden = true
            placeholder.isHidden = false
            placeholder.show(message: conversation == nil ? MailStrings.noSelection : "", loading: conversation != nil)
            refreshMembers()
            if let id = conversation?.latest.id {
                lookupTask = Task { [weak self, source = model.source] in
                    let changed = (try? await source.loadConversation(containing: id)) == true
                    if changed, !Task.isCancelled { self?.refreshMembers() }
                }
            }
        } else if requestedFocus != focus {
            requestedFocus = focus
            pendingFocus = focus
            cardLayoutChanged()
        }
        if !opening, anchorChanged { refreshMembers() }
        if rowChanged || opening { updateToolbar() }
    }

    private func refreshMembers() {
        guard let conversation else { return }
        membershipTask?.cancel()
        let scope = scope
        membershipTask = Task { [weak self, source = model.source] in
            do {
                let members = try await source.conversation(containing: conversation.latest.id, scope: scope)
                guard let self, !Task.isCancelled else { return }
                model.updateSelectedMembers(members, key: conversation.key)
                updateCards(members, scope: Set(scope))
                let opened = members.filter { self.openedMemberIDs.insert($0.id).inserted }
                await model.markConversationRead(opened)
            } catch {
                guard let self, !Task.isCancelled, cards.isEmpty else { return }
                placeholder.show(message: MailStrings.loadFailed, actionTitle: MailStrings.retry)
            }
        }
    }

    private func updateCards(_ messages: [MailMessageSummary], scope: Set<UUID>) {
        var existing = Dictionary(uniqueKeysWithValues: cards.map { ($0.message.id, $0) })
        let updated = messages.map { message in
            if let card = existing.removeValue(forKey: message.id) {
                card.update(message, scope: scope)
                return card
            }
            return MailReaderCard(message: message, scope: scope, reader: self, scheme: scheme)
        }
        existing.values.forEach(remove)
        for (index, card) in updated.enumerated() {
            let slot = index + 1
            if stack.arrangedSubviews.indices.contains(slot), stack.arrangedSubviews[slot] === card { continue }
            if cards.contains(where: { $0 === card }) { stack.removeArrangedSubview(card) }
            stack.insertArrangedSubview(card, at: slot)
            if !cards.contains(where: { $0 === card }) {
                card.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
            }
        }
        cards = updated
        subject.stringValue = MailPresentation.subject(messages.last?.subject ?? conversation?.latest.subject ?? "")
        placeholder.isHidden = true
        scrollView.isHidden = false
        cardLayoutChanged()
    }

    private func remove(_ card: MailReaderCard) {
        if findCard === card { findCard = nil }
        card.detach()
        stack.removeArrangedSubview(card)
        card.removeFromSuperview()
    }

    func cardLayoutChanged() {
        guard let focus = pendingFocus, let index = cards.firstIndex(where: { $0.message.id == focus }) else { return }
        view.layoutSubtreeIfNeeded()
        let card = cards[index]
        let rect = card.convert(card.bounds, to: document)
        scroll(to: NSPoint(x: 0, y: max(0, rect.minY - 12)))
        if cards.prefix(index).allSatisfy(\.layoutSettled) { pendingFocus = nil }
    }

    private func scroll(to point: NSPoint) {
        let clip = scrollView.contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: point, size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    private func updateToolbar() {
        toolbar.arrangedSubviews.forEach { toolbar.removeArrangedSubview($0); $0.removeFromSuperview() }
        guard let conversation else { return }
        let archive = MistButton(symbol: "archivebox", title: MailStrings.archive, size: .regular)
        archive.isEnabled = false
        archive.onClick = { [weak self] in self?.model.perform(.archive, conversation: conversation) }
        toolbar.addArrangedSubview(archive)
        Task { [source = model.source] in archive.isEnabled = await source.canArchive(conversation.latest.id) }
        for (symbol, action) in [("trash", MailPageAction.delete), (conversation.isFlagged ? "flag.fill" : "flag", .flagged(!conversation.isFlagged)),
                                 (conversation.isUnread ? "envelope.open" : "envelope.badge", .seen(conversation.isUnread))] {
            let button = MistButton(symbol: symbol, title: action.title, size: .regular)
            button.onClick = { [weak self] in self?.model.perform(action, conversation: conversation) }
            toolbar.addArrangedSubview(button)
        }
        let move = MistPopUpButton(pullsDown: true)
        move.menu = MailMessageMenus.moveMenu(for: conversation, model: model)
        move.menu?.insertItem(withTitle: MailStrings.move, action: nil, keyEquivalent: "", at: 0)
        toolbar.addArrangedSubview(move)
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal); toolbar.addArrangedSubview(spacer)
        for (symbol, title, kind) in Self.replyActions.dropFirst() + Self.replyActions.prefix(1) {
            let button = kind == .reply ? MistButton(title: title, role: .primary, size: .regular) : MistButton(symbol: symbol, title: title, size: .regular)
            button.onClick = { [weak self] in
                guard let self else { return }
                if let target = model.replyTarget(in: cards.map(\.message)) { compose(kind, to: target) }
                else { Task { self.compose(kind, to: await self.model.replyTarget(for: conversation)) } }
            }
            toolbar.addArrangedSubview(button)
        }
    }

    func compose(_ kind: MailReplyKind, to message: MailMessageSummary) {
        Task { [model] in
            if kind == .forward { await model.forward(message) }
            else { await model.reply(to: message, all: kind == .replyAll) }
        }
    }
    func activateLink(_ url: URL, accountID: UUID) {
        if let prefill = MailComposeFormatting.mailto(url, accountID: accountID) {
            Task { [model] in await model.newMessage(prefill: prefill) }
        } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") { openLink?(url) }
    }

    func performPageCommand(_ command: CommandWrapper) {
        switch command {
        case .IDC_ZOOM_PLUS: zoom = MarkdownReaderZoom.step(zoom, up: true)
        case .IDC_ZOOM_MINUS: zoom = MarkdownReaderZoom.step(zoom, up: false)
        case .IDC_ZOOM_NORMAL: zoom = 1
        case .IDC_FIND: findBar.open(); find(forward: true)
        case .IDC_FIND_NEXT, .IDC_FIND_PREVIOUS: findBar.open(); find(forward: command == .IDC_FIND_NEXT)
        default: break
        }
    }

    private func find(forward: Bool) {
        findTask?.cancel()
        let query = findBar.query
        let ready = cards.filter(\.bodyReady)
        let reset = query != findQuery
        findQuery = query
        let previous = reset ? nil : findCard
        findTask = Task { [weak self] in
            guard let self else { return }
            if reset {
                findCard = nil
                for card in ready {
                    await clearFind(in: card)
                    guard !Task.isCancelled else { return }
                }
            }
            guard !query.isEmpty else { findBar.setResult(""); return }
            let ordered = forward ? ready : Array(ready.reversed())
            let first = previous.flatMap { card in ordered.firstIndex(where: { $0 === card }) } ?? 0
            let cycle = Array(ordered.dropFirst(first)) + Array(ordered.prefix(first))
            let wrap = previous.flatMap { selected in ordered.first { $0 === selected } }.map { [$0] } ?? []
            let config = WKFindConfiguration()
            config.backwards = !forward
            for (index, card) in (cycle + wrap).enumerated() {
                guard !Task.isCancelled else { return }
                // A second visit to the original card wraps to its other end.
                config.wraps = index == cycle.count
                let result = try? await card.webView.find(query, configuration: config)
                guard !Task.isCancelled, cards.contains(where: { $0 === card }) else { return }
                if result?.matchFound == true {
                    if let previous, previous !== card { await clearFind(in: previous) }
                    guard !Task.isCancelled else { return }
                    findCard = card
                    findBar.setResult(MailStrings.found)
                    await scrollToMatch(in: card)
                    return
                }
            }
            findBar.setResult(MailStrings.notFound)
        }
    }

    private func scrollToMatch(in card: MailReaderCard) async {
        let script = """
            const selection = window.getSelection();
            if (!selection.rangeCount) return null;
            const rect = selection.getRangeAt(0).getBoundingClientRect();
            return [rect.x, rect.y, rect.width, rect.height];
            """
        let result = try? await card.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        guard !Task.isCancelled, cards.contains(where: { $0 === card }) else { return }
        view.layoutSubtreeIfNeeded()
        let rect: NSRect
        if let values = result as? [CGFloat], values.count == 4 {
            let webFrame = card.webView.convert(card.webView.bounds, to: document)
            rect = NSRect(x: webFrame.minX, y: webFrame.minY + values[1] * zoom, width: webFrame.width, height: max(1, values[3] * zoom))
        } else {
            let frame = card.convert(card.bounds, to: document)
            rect = NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: 1)
        }
        document.scrollToVisible(rect.insetBy(dx: 0, dy: -12))
    }

    private func clearFind(in card: MailReaderCard) async {
        // A search that matches nothing clears WebKit's yellow match.
        _ = try? await card.webView.find("\u{1}" + UUID().uuidString, configuration: WKFindConfiguration())
    }
    func closeFind() {
        let wasOpen = findBar.isOpen
        findBar.hide()
        findBar.setResult("")
        findTask?.cancel()
        findQuery = ""
        findCard = nil
        if wasOpen {
            for card in cards { card.webView.find("\u{1}" + UUID().uuidString, configuration: WKFindConfiguration()) { _ in } }
        }
    }
    var isFindOpen: Bool { findBar.isOpen }
    override func cancelOperation(_ sender: Any?) {
        if findBar.isOpen { closeFind() }
        else { nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender) }
    }

    enum AttachmentMode { case preview, open, save, download }
    func openAttachment(_ attachment: MailAttachment, mode: AttachmentMode, sender: MailBodyWebView) {
        Task { [weak self, weak sender, source = model.source] in
            do {
                let file = try await source.attachmentFile(attachment.id)
                guard let self else { return }
                switch mode {
                case .open: NSWorkspace.shared.open(file)
                case .preview:
                    previewFile = file
                    view.window?.makeFirstResponder(sender)
                    if let panel = QLPreviewPanel.shared() { panel.updateController(); panel.reloadData(); panel.makeKeyAndOrderFront(nil) }
                case .save:
                    let panel = NSSavePanel(); panel.nameFieldStringValue = attachment.part.filename ?? MailStrings.attachment
                    guard let window = view.window else { return }
                    panel.beginSheetModal(for: window) { response in
                        guard response == .OK, let destination = panel.url else { return }
                        do {
                            try Data(contentsOf: file, options: .mappedIfSafe).write(to: destination, options: .atomic)
                        } catch { self.model.showError(MailStrings.attachmentFailed) }
                    }
                case .download:
                    let saved = try Self.saveToDownloads(file, name: attachment.part.filename ?? MailStrings.attachment)
                    // Bounces the Dock's Downloads stack, as browsers do.
                    DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: saved.path)
                }
            } catch { self?.model.showError(MailStrings.attachmentFailed) }
        }
    }
    /// Copies the file into Downloads, numbering the name ("name (1).pdf") rather than replacing a file there.
    private static func saveToDownloads(_ file: URL, name: String) throws -> URL {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let base = (name as NSString).lastPathComponent
        let name = (["", ".", "..", "/"].contains(base) ? MailStrings.attachment : base) as NSString
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        var index = 0
        while true {
            let candidate = index == 0 ? name as String
                : "\(name.deletingPathExtension) (\(index))" + (name.pathExtension.isEmpty ? "" : ".\(name.pathExtension)")
            let url = folder.appendingPathComponent(candidate)
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                index += 1
            }
        }
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewFile == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { previewFile as NSURL? }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { previewFile != nil }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self; panel.delegate = self }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil; panel.delegate = nil }

    private final class DocumentView: NSView {
        var onLayout: (() -> Void)?
        override var isFlipped: Bool { true }
        override func layout() {
            super.layout()
            onLayout?()
        }
    }
}
