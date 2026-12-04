import AppKit
import Combine

/// Views for just the rows a popup's list shows, reused as it scrolls and as its rows change: building a row per
/// match made opening a long list stall.
@MainActor
private final class MistVisibleRowPool<Row: NSView> {
    private let document: NSView
    private let rowHeight: CGFloat
    private let make: () -> Row
    private var spare: [Row] = []
    private(set) var shown: [Int: Row] = [:]
    var ordered: [Row] { shown.keys.sorted().compactMap { shown[$0] } }

    init(document: NSView, rowHeight: CGFloat, make: @escaping () -> Row) {
        self.document = document
        self.rowHeight = rowHeight
        self.make = make
    }

    /// The rows intersecting the clip view's bounds plus one spare. Before the list has a size, the rows its
    /// `listHeight` will show.
    func visibleRange(count: Int, in clip: NSClipView, fallbackHeight: CGFloat) -> Range<Int> {
        let bounds = clip.bounds
        let height = bounds.height > 0 ? bounds.height : fallbackHeight
        let first = max(0, Int(floor(bounds.minY / rowHeight)))
        let end = min(count, Int(ceil((bounds.minY + height) / rowHeight)) + 1)
        return first < end ? first..<end : 0..<0
    }

    /// Shows a row for each index in `range`. Rows already showing their index are configured again only on `reload`.
    func show(_ range: Range<Int>, width: CGFloat, reload: Bool, configure: (Row, Int) -> Void) {
        for (index, row) in shown where !range.contains(index) {
            shown[index] = nil
            row.removeFromSuperview()
            spare.append(row)
        }
        for index in range {
            let row: Row
            if let existing = shown[index] {
                row = existing
                if reload { configure(row, index) }
            } else {
                row = spare.popLast() ?? make()
                configure(row, index)
                shown[index] = row
                document.addSubview(row)
            }
            row.frame = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: width, height: rowHeight)
        }
    }

    /// Scrolls the least distance that shows row `index`, setting the origin outright: with `scrollToVisible`,
    /// arrow keys pressed faster than the list scrolled overshot the selection in the running app.
    func reveal(_ index: Int, in scrollView: NSScrollView) {
        let clip = scrollView.contentView
        let visible = clip.bounds
        guard visible.height > 0 else { return }
        let top = CGFloat(index) * rowHeight
        let y: CGFloat
        if top < visible.minY {
            y = top
        } else if top + rowHeight > visible.maxY {
            y = top + rowHeight - visible.height
        } else {
            return
        }
        clip.setBoundsOrigin(NSPoint(x: visible.minX, y: min(max(0, y), max(0, document.frame.height - visible.height))))
        scrollView.reflectScrolledClipView(clip)
    }
}

final class MistTabMentionPopup: NSView {
    private let scroll = NSScrollView()
    private let document = MistSlashCommandDocument()
    private lazy var pool = MistVisibleRowPool<MistTabMentionRow>(document: document, rowHeight: 44) { [unowned self] in self.makeRow() }
    private var scrollSubscription: AnyCancellable?
    private(set) var matches: [AgentTabMention] = []
    private(set) var currentTabId: Int?
    private var selectedIndex = 0
    private var initialMouseLocation = NSEvent.mouseLocation
    private var icon: (AgentTabMention) -> NSImage? = { _ in nil }
    var onComplete: ((AgentTabMention) -> Void)?
    var onHeightChange: (() -> Void)?
    var listHeight: CGFloat { CGFloat(min(6, matches.count)) * 44 }
    var selectedMention: AgentTabMention? { matches.indices.contains(selectedIndex) ? matches[selectedIndex] : nil }

    init() {
        super.init(frame: .zero)
        isHidden = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = document
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        setAccessibilityRole(.list)
        scrollSubscription = NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: scroll.contentView)
            .sink { [weak self] _ in self?.showVisibleRows(reload: false) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ matches: [AgentTabMention], current: AgentTabMention? = nil, icon: @escaping (AgentTabMention) -> NSImage? = { _ in nil }) {
        let matches = current.map { [$0] + matches } ?? matches
        guard self.matches != matches || currentTabId != current?.tabId else { return }
        let oldHeight = listHeight
        self.matches = matches
        currentTabId = current?.tabId
        self.icon = icon
        selectedIndex = 0
        initialMouseLocation = NSEvent.mouseLocation
        document.frame.size.height = CGFloat(matches.count) * 44
        isHidden = matches.isEmpty
        showVisibleRows(reload: true)
        needsLayout = true
        select(0)
        if oldHeight != listHeight { onHeightChange?() }
    }
    func move(_ delta: Int) {
        guard !matches.isEmpty else { return }
        initialMouseLocation = NSEvent.mouseLocation
        select((selectedIndex + delta + matches.count) % matches.count)
    }
    private func makeRow() -> MistTabMentionRow {
        let row = MistTabMentionRow()
        row.onHover = { [weak self, unowned row] in
            guard let self, NSEvent.mouseLocation != self.initialMouseLocation else { return }
            self.select(row.index, scroll: false)
        }
        row.onClick = { [weak self, unowned row] in
            guard let self, self.matches.indices.contains(row.index) else { return }
            self.onComplete?(self.matches[row.index])
        }
        return row
    }
    private func configure(_ row: MistTabMentionRow, at index: Int) {
        let mention = matches[index]
        let pinned = !mention.isGroup && mention.tabId == currentTabId
        row.index = index
        row.configure(mention: mention, image: icon(mention),
                      primaryText: pinned ? AgentChatStrings.currentTab : nil,
                      secondaryText: pinned ? mention.title : mention.secondaryLabel(in: matches),
                      secondaryLineBreakMode: pinned ? .byTruncatingTail : .byTruncatingMiddle)
    }
    private func showVisibleRows(reload: Bool) {
        let range = pool.visibleRange(count: matches.count, in: scroll.contentView, fallbackHeight: listHeight)
        pool.show(range, width: scroll.contentSize.width, reload: reload) { configure($0, at: $1) }
        for (index, row) in pool.shown { row.isSelected = index == selectedIndex }
        setAccessibilityChildren(pool.ordered)
    }
    private func select(_ index: Int, scroll: Bool = true) {
        selectedIndex = index
        if scroll, matches.indices.contains(index) { pool.reveal(index, in: self.scroll) }
        showVisibleRows(reload: false)
    }
    override func layout() {
        super.layout()
        scroll.frame = bounds
        document.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: CGFloat(matches.count) * 44)
        showVisibleRows(reload: false)
    }
}

/// The draft's tab mentions above the composer, on the kit's inner card.
final class MistTabMentionBanner: NSView {
    private(set) var mentions: [AgentTabMention] = []
    private(set) var rows: [MistTabMentionRow] = []
    private let surface = MistCardView(style: .inner)
    var onRemove: ((String) -> Void)?
    var listHeight: CGFloat { CGFloat(mentions.count) * 44 }

    init() {
        super.init(frame: .zero)
        isHidden = true
        addSubview(surface)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ tokens: [AgentTabMention], tabs: [Tab], groups: [MistMentionGroup] = []) {
        let open = Dictionary(tabs.map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let mentions = tokens.filter { seen.insert($0.key).inserted }.map {
            var mention = $0
            if let group = mention.group {
                if let live = groups.first(where: { $0.info.token == group.token }) {
                    mention = AgentTabMention(group: live)
                    mention.range = $0.range
                } else {
                    mention.closed = true
                }
            } else {
                mention.closed = open[mention.tabId] == nil
            }
            return mention
        }
        guard self.mentions != mentions else { return }
        self.mentions = mentions
        rows.forEach { $0.removeFromSuperview() }
        rows = mentions.map { mention in
            var image: NSImage?
            if let group = mention.group, let color = GroupColor(rawValue: group.color) {
                image = NSImage.tabGroupColorSwatch(for: color, cornerRadius: 6)
            } else if !mention.isGroup {
                image = open[mention.tabId].flatMap { $0.liveFaviconData ?? $0.cachedFaviconData }.flatMap(NSImage.init(data:))
            }
            let row = MistTabMentionRow(mention: mention, image: image)
            row.onRemove = { [weak self] in self?.onRemove?(mention.key) }
            row.alphaValue = mention.closed ? 0.45 : 1
            addSubview(row)
            return row
        }
        isHidden = mentions.isEmpty
        needsLayout = true
    }
    override func layout() {
        super.layout()
        surface.frame = bounds
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0, y: bounds.height - CGFloat(index + 1) * 44, width: bounds.width, height: 44)
        }
    }
}

/// A tab as a kit list row: its title and a secondary line, gray while selected.
final class MistTabMentionRow: HoverableView {
    private let icon = NSImageView()
    private let title = NSTextField.mistLabel(style: .rowHeadline)
    private let host = NSTextField.mistLabel(style: .secondary)
    private var moveArea: NSTrackingArea?
    /// The list position this row shows while pooled in a popup.
    var index = 0
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?
    let removeButton = MistIconButton(symbol: "xmark", title: AgentChatStrings.removeMention)
    var onRemove: (() -> Void)? {
        didSet { removeButton.isHidden = onRemove == nil; needsLayout = true }
    }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        backgroundColor = .clear
        hoveredColor = .clear
        layer?.cornerRadius = MistRowStyle.list.radius
        phi.selectedColor = ThemedColor.mistSelectedFill.mapper
        icon.imageScaling = .scaleProportionallyDown
        [icon, title, host].forEach { addSubview($0) }
        removeButton.onClick = { [weak self] in self?.onRemove?() }
        removeButton.isHidden = true
        addSubview(removeButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    convenience init(mention: AgentTabMention, image: NSImage?, primaryText: String? = nil, secondaryText: String? = nil, secondaryLineBreakMode: NSLineBreakMode = .byTruncatingMiddle) {
        self.init()
        configure(mention: mention, image: image, primaryText: primaryText, secondaryText: secondaryText, secondaryLineBreakMode: secondaryLineBreakMode)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(mention: AgentTabMention, image: NSImage?, primaryText: String? = nil, secondaryText: String? = nil, secondaryLineBreakMode: NSLineBreakMode = .byTruncatingMiddle) {
        icon.image = image ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        title.stringValue = primaryText ?? mention.title
        host.stringValue = secondaryText ?? mention.secondaryText
        host.lineBreakMode = secondaryLineBreakMode
        setAccessibilityLabel(title.stringValue + ". " + host.stringValue)
    }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 10, y: 14, width: 16, height: 16)
        let reserved: CGFloat = onRemove == nil ? 46 : 76
        title.frame = NSRect(x: 36, y: 23, width: max(0, bounds.width - reserved), height: 17)
        host.frame = NSRect(x: 36, y: 5, width: max(0, bounds.width - reserved), height: 16)
        removeButton.frame = NSRect(x: max(0, bounds.width - 34), y: 10, width: 24, height: 24)
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); onHover?() }
    override func mouseMoved(with event: NSEvent) { onHover?() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let moveArea { removeTrackingArea(moveArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        moveArea = area
    }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === removeButton ? hit : self
    }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// An inline list shared by the NTP and chat cards. The editor owns its interaction.
final class MistSlashCommandPopup: NSView {
    static let rowHeight: CGFloat = 44
    private let scrollView = NSScrollView()
    private let document = MistSlashCommandDocument()
    private lazy var pool = MistVisibleRowPool<MistSlashCommandRow>(document: document, rowHeight: Self.rowHeight) { [unowned self] in self.makeRow() }
    private var scrollSubscription: AnyCancellable?
    private(set) var matches: [ClaudeCodeSlashMatch] = []
    private(set) var selectedIndex = 0
    var mouseLocation: () -> NSPoint = { NSEvent.mouseLocation }
    private var initialMouseLocation: NSPoint?
    /// The widest name among all matches, shown or not, so the column holds still while the list scrolls.
    private var widestName: CGFloat = 0
    private var nameWidths: [String: CGFloat] = [:]
    var onComplete: ((ClaudeCodeSlashCommand) -> Void)?
    var onHeightChange: (() -> Void)?
    var listHeight: CGFloat { CGFloat(min(6, matches.count)) * Self.rowHeight }
    var selectedCommand: ClaudeCodeSlashCommand? {
        matches.indices.contains(selectedIndex) ? matches[selectedIndex].command : nil
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = document
        scrollView.contentView.postsBoundsChangedNotifications = true
        addSubview(scrollView)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(NSLocalizedString("browser.claudeCode.slashCommands", value: "Commands and skills", comment: "Claude Code composer - Accessibility label for the slash command suggestion list"))
        scrollSubscription = NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: scrollView.contentView)
            .sink { [weak self] _ in self?.showVisibleRows(reload: false) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ matches: [ClaudeCodeSlashMatch]) {
        guard self.matches != matches else { return }
        let oldHeight = listHeight
        initialMouseLocation = mouseLocation()
        self.matches = matches
        selectedIndex = 0
        if nameWidths.count > 4096 { nameWidths.removeAll() }
        widestName = matches.map(nameWidth).max() ?? 0
        document.frame.size.height = CGFloat(matches.count) * Self.rowHeight
        isHidden = matches.isEmpty
        showVisibleRows(reload: true)
        needsLayout = true
        select(0)
        if oldHeight != listHeight { onHeightChange?() }
    }

    func move(_ delta: Int) {
        guard !matches.isEmpty else { return }
        initialMouseLocation = mouseLocation()
        select((selectedIndex + delta + matches.count) % matches.count)
    }

    private func nameWidth(_ match: ClaudeCodeSlashMatch) -> CGFloat {
        let key = match.command.name + "\u{0}" + match.matchedCharacters.map(String.init).joined(separator: ",") + "\u{0}" + match.command.argumentHint
        if let width = nameWidths[key] { return width }
        let width = MistSlashCommandRow.nameWidth(for: match)
        nameWidths[key] = width
        return width
    }

    private func makeRow() -> MistSlashCommandRow {
        let row = MistSlashCommandRow()
        row.onHover = { [weak self, unowned row] in
            guard let self, self.mouseLocation() != self.initialMouseLocation,
                  self.selectedIndex != row.index else { return }
            self.select(row.index, scroll: false)
        }
        row.onClick = { [weak self, unowned row] in
            guard let self, self.matches.indices.contains(row.index) else { return }
            self.onComplete?(self.matches[row.index].command)
        }
        return row
    }

    private func showVisibleRows(reload: Bool) {
        let width = scrollView.contentSize.width
        let column = min(width * 0.5, widestName)
        let range = pool.visibleRange(count: matches.count, in: scrollView.contentView, fallbackHeight: listHeight)
        pool.show(range, width: width, reload: reload) { row, index in row.configure(matches[index], index: index) }
        for (index, row) in pool.shown {
            row.nameColumnWidth = column
            row.isSelected = index == selectedIndex
        }
        setAccessibilityChildren(pool.ordered)
    }

    private func select(_ index: Int, scroll: Bool = true) {
        selectedIndex = index
        if scroll, matches.indices.contains(index) { pool.reveal(index, in: scrollView) }
        showVisibleRows(reload: false)
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        document.frame = NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: CGFloat(matches.count) * Self.rowHeight)
        showVisibleRows(reload: false)
    }
}

private final class MistSlashCommandDocument: NSView {
    override var isFlipped: Bool { true }
}

/// A command as a kit list row: its name in monospace, like code, beside its description.
private final class MistSlashCommandRow: HoverableView {
    private static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    private static let boldFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .bold)
    /// Measures hints off screen, so the popup sizes the name column from every match without a row per match.
    private static let measuringHint: NSTextField = {
        let label = NSTextField(labelWithString: "")
        label.font = font
        return label
    }()
    private let nameLabel = NSTextField(labelWithString: "")
    private let descriptionLabel = NSTextField.mistWrappingLabel(style: .secondary)
    private let hintLabel = NSTextField(labelWithString: "")
    private var mouseMoveArea: NSTrackingArea?
    /// The list position this row shows while pooled.
    var index = 0
    var nameColumnWidth: CGFloat = 0 { didSet { if nameColumnWidth != oldValue { needsLayout = true } } }
    /// The drawn name plus the text cell's 2 pt padding on each side; the label's intrinsic width comes out short.
    private var nameTextWidth: CGFloat { ceil(nameLabel.attributedStringValue.size().width) + 4 }
    var onHover: (() -> Void)?
    var onClick: (() -> Void)?

    /// `/name` with the matched characters bold. An attributed value's own paragraph style overrides the label's
    /// line break mode; without one it word-wraps.
    private static func attributedName(for match: ClaudeCodeSlashMatch) -> NSAttributedString {
        let command = match.command
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let name = NSMutableAttributedString(string: "/" + command.name, attributes: [.font: font, .paragraphStyle: style])
        for offset in match.matchedCharacters {
            let start = command.name.index(command.name.startIndex, offsetBy: offset)
            let range = NSRange(start..<command.name.index(after: start), in: command.name)
            name.addAttribute(.font, value: boldFont, range: NSRange(location: range.location + 1, length: range.length))
        }
        return name
    }

    private static func hint(for command: ClaudeCodeSlashCommand) -> String {
        command.argumentHint.isEmpty ? "" : " " + command.argumentHint
    }

    /// The name column width this match needs: its drawn name and hint, as `layout` places them.
    static func nameWidth(for match: ClaudeCodeSlashMatch) -> CGFloat {
        measuringHint.stringValue = hint(for: match.command)
        return ceil(attributedName(for: match).size().width) + 4 + measuringHint.intrinsicContentSize.width
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        backgroundColor = .clear
        hoveredColor = .clear
        layer?.cornerRadius = MistRowStyle.list.radius
        phi.selectedColor = ThemedColor.mistSelectedFill.mapper
        nameLabel.font = Self.font
        nameLabel.phi.setTextColor(.textPrimary)
        nameLabel.lineBreakMode = .byTruncatingTail
        descriptionLabel.maximumNumberOfLines = 2
        descriptionLabel.lineBreakMode = .byWordWrapping
        descriptionLabel.cell?.truncatesLastVisibleLine = true
        addSubview(nameLabel)
        addSubview(descriptionLabel)
        // Keep the hint separately themed while the command's matched characters stay bold.
        hintLabel.font = Self.font
        hintLabel.phi.setTextColor(.textSecondary)
        hintLabel.lineBreakMode = .byTruncatingTail
        addSubview(hintLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ match: ClaudeCodeSlashMatch, index: Int) {
        self.index = index
        let command = match.command
        nameLabel.attributedStringValue = Self.attributedName(for: match)
        let description = command.displayDescription
        descriptionLabel.stringValue = description
        hintLabel.stringValue = Self.hint(for: command)
        setAccessibilityLabel("/" + command.name + ". " + description)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The label spans the column so a name truncates only when the column itself is capped.
        let nameWidth = min(nameColumnWidth, nameTextWidth)
        nameLabel.frame = NSRect(x: 10, y: 13, width: nameColumnWidth, height: 18)
        hintLabel.frame = NSRect(x: 10 + nameWidth, y: 13, width: max(0, nameColumnWidth - nameWidth), height: 18)
        let x = 10 + nameColumnWidth + 16
        let width = max(0, bounds.width - x - 10)
        let size = descriptionLabel.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 34)) ?? .zero
        let height = min(34, size.height)
        descriptionLabel.frame = NSRect(x: x, y: (bounds.height - height) / 2, width: width, height: height)
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); onHover?() }
    override func mouseMoved(with event: NSEvent) { onHover?() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let mouseMoveArea { removeTrackingArea(mouseMoveArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        mouseMoveArea = area
    }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}
