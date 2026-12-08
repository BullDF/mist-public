import AppKit
import UniformTypeIdentifiers

final class MistAttachmentStrip: NSScrollView {
    private let strip = NSView()
    var onOpen: ((Int) -> Void)?

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        documentView = strip
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ attachments: [AgentAttachment], onRemove: @escaping (Int) -> Void) {
        strip.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 0
        for (index, attachment) in attachments.enumerated() {
            let chip: NSView
            let width: CGFloat
            let open: () -> Void = { [weak self] in self?.onOpen?(index) }
            let remove = { onRemove(index) }
            switch attachment {
            case let .image(image):
                chip = MistAttachmentThumbnail(image: NSImage(data: image.data), onOpen: open, corner: .remove(MistAttachmentThumbnail.removeImageLabel, action: remove))
                width = 56
            case let .file(file):
                chip = MistAttachmentFileCard(file: file, onOpen: open, onRemove: remove)
                width = MistAttachmentFileCard.size.width
            }
            chip.frame = NSRect(x: x, y: 0, width: width, height: 56)
            strip.addSubview(chip)
            x += width + 8
        }
        strip.frame = NSRect(x: 0, y: 0, width: max(0, x - 8), height: 56)
    }
}

class MistAttachmentThumbnail: NSView, MistPointingHandControl {
    /// The button a hovered attachment shows on its corner: remove in the composers, download in Mail's reader.
    /// Remove is a dark badge, which reads over a photo; download a gray shade in the theme's grays.
    struct Corner {
        let image: NSImage?, shaded: Bool, label: String, action: () -> Void
        var side: CGFloat { shaded ? 22 : 18 }
        static func remove(_ label: String, action: @escaping () -> Void) -> Corner {
            Corner(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil), shaded: false, label: label, action: action)
        }
        static func download(_ label: String, action: @escaping () -> Void) -> Corner {
            Corner(image: .mistDownload, shaded: true, label: label, action: action)
        }
    }
    static var removeImageLabel: String { NSLocalizedString("browser.newTabPage.claudeCode.removeImage", value: "Remove Image", comment: "Claude Code - Accessibility label for removing an attached image") }
    static var removeFileLabel: String { NSLocalizedString("browser.newTabPage.claudeCode.removeFile", value: "Remove File", comment: "Claude Code - Accessibility label for removing an attached file") }

    let cornerButton = NSButton()
    /// The corner button's gap from the top and right edges.
    class var cornerInset: CGFloat { 2 }
    private let corner: Corner?
    private let onOpen: () -> Void
    private var hoverArea: NSTrackingArea?
    /// Under the pointer and in front: a tracking area also fires under a view laid over it (Mail's recipient
    /// suggestions over compose's attachments), so each enter and move is hit-tested.
    private(set) var isHovered = false { didSet { if isHovered != oldValue { hoverDidChange() } } }
    /// The right-click menu; Mail's attachments use it.
    var contextMenu: (() -> NSMenu)?
    var isEnabled = true {
        didSet {
            alphaValue = isEnabled ? 1 : 0.5
            cornerButton.isEnabled = isEnabled
            pointingHandDidChange()
        }
    }
    var showsPointingHand: Bool { isEnabled }

    /// Without `corner`, the attachment has no corner button.
    init(image: NSImage?, onOpen: @escaping () -> Void, corner: Corner?) {
        self.corner = corner
        self.onOpen = onOpen
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = MistKit.Radius.innerCard
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        layer?.contentsGravity = .resizeAspectFill
        phiLayer?.setBackgroundColor(.mistChipFill)
        phiLayer?.setBorderColor(.mistHairline)
        if let corner {
            cornerButton.image = corner.image
            cornerButton.imageScaling = .scaleNone
            cornerButton.isBordered = false
            cornerButton.wantsLayer = true
            if corner.shaded {
                cornerButton.phi.setContentTintColor(.textSecondary)
                cornerButton.phiLayer?.setBackgroundColor(.mistSelectedFill)
            } else {
                cornerButton.contentTintColor = .white
                cornerButton.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
            }
            cornerButton.layer?.cornerRadius = corner.side / 2
            cornerButton.frame = NSRect(x: 0, y: 0, width: corner.side, height: corner.side)
            cornerButton.target = self
            cornerButton.action = #selector(performCorner)
            cornerButton.setAccessibilityLabel(corner.label)
            // Keep the control in the accessibility tree even outside hover.
            cornerButton.alphaValue = 0
            addSubview(cornerButton)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(AgentChatStrings.image)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        layer?.borderWidth = MistKit.borderWidth
        let inset = Self.cornerInset + cornerButton.frame.width
        cornerButton.frame.origin = NSPoint(x: bounds.width - inset, y: bounds.height - inset)
    }
    override func resetCursorRects() { addPointingHandCursorRect() }
    // A file card's icon and labels are controls that would take its click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit == nil || hit === cornerButton ? hit : self
    }
    override func mouseUp(with event: NSEvent) {
        if isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) { onOpen() }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let contextMenu else { return super.menu(for: event) }
        return isEnabled ? contextMenu() : nil
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onOpen(); return true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }
    override func mouseEntered(with event: NSEvent) { isHovered = isFrontmost(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { isHovered = isFrontmost(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func viewDidHide() { super.viewDidHide(); isHovered = false }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); isHovered = false }
    func hoverDidChange() { cornerButton.alphaValue = isHovered ? 1 : 0 }
    @objc private func performCorner() { corner?.action() }
}

/// A file attachment as a card: its icon, its name, and its kind (and size, if given) below.
/// The composers and Mail share it.
final class MistAttachmentFileCard: MistAttachmentThumbnail {
    static let size = NSSize(width: 200, height: 56)
    private static let textWidth: CGFloat = 134
    /// Clear of the card's rounded border, where 2 pt left the button touching it.
    override class var cornerInset: CGFloat { 5 }
    override var isEnabled: Bool { didSet { updateFill() } }

    convenience init(file: AgentFileAttachment, onOpen: @escaping () -> Void, onRemove: @escaping () -> Void) {
        self.init(icon: NSWorkspace.shared.icon(forFile: file.url.path), name: file.url.lastPathComponent,
            kind: UTType(filenameExtension: file.url.pathExtension)?.localizedDescription, onOpen: onOpen,
            corner: .remove(Self.removeFileLabel, action: onRemove))
    }

    init(icon: NSImage, name: String, kind: String?, size: String? = nil, onOpen: @escaping () -> Void, corner: Corner?) {
        super.init(image: nil, onOpen: onOpen, corner: corner)
        setAccessibilityLabel(name)
        updateFill()
        let iconView = MistIconTileView(.icon(icon), side: 32)
        iconView.frame = NSRect(x: 12, y: 12, width: 32, height: 32)
        addSubview(iconView, positioned: .below, relativeTo: nil)
        let detailFont = MistTextStyle.secondary.nsFont
        // A label draws its text 2 pt in from each side.
        let detail = Self.detail(kind: kind, size: size, width: Self.textWidth - 4, font: detailFont)
        let nameLabel = NSTextField(labelWithString: name)
        nameLabel.applyMistStyle(.rowHeadline)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        let nameHeight = ceil(nameLabel.intrinsicContentSize.height)
        let detailHeight = ceil(NSTextField.mistLabel(style: .secondary).intrinsicContentSize.height)
        let bottom = (Self.size.height - nameHeight - detailHeight - 2) / 2
        // The name ends before the corner button, which would cover its last letters while hovered.
        let nameWidth = corner.map { Self.size.width - Self.cornerInset - $0.side - 3 - 54 } ?? Self.textWidth
        nameLabel.frame = NSRect(x: 54, y: detail == nil ? (Self.size.height - nameHeight) / 2 : bottom + detailHeight + 2, width: nameWidth, height: nameHeight)
        addSubview(nameLabel, positioned: .below, relativeTo: nil)
        if let detail {
            let label = NSTextField(labelWithString: detail)
            label.applyMistStyle(.secondary)
            label.lineBreakMode = .byTruncatingTail
            label.frame = NSRect(x: 54, y: bottom, width: Self.textWidth, height: detailHeight)
            addSubview(label, positioned: .below, relativeTo: nil)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hoverDidChange() { super.hoverDidChange(); updateFill() }
    private func updateFill() { phiLayer?.setBackgroundColor(isHovered && isEnabled ? .mistHoverFill : .clear) }

    /// "kind · size"; a kind too long to fit is shortened so the size stays whole.
    private static func detail(kind: String?, size: String?, width: CGFloat, font: NSFont) -> String? {
        guard let kind else { return size }
        guard let size else { return kind }
        let suffix = " · " + size
        func fits(_ text: String) -> Bool { (text as NSString).size(withAttributes: [.font: font]).width <= width }
        if fits(kind + suffix) { return kind + suffix }
        var head = kind
        while !head.isEmpty, !fits(head + "…" + suffix) { head.removeLast() }
        return head.trimmingCharacters(in: .whitespaces) + "…" + suffix
    }
}

final class MistComposerCard: NSView {
    var acceptsAttachments: (() -> Bool)?
    var onDrop: ((NSPasteboard) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let surface = MistCardView(style: .input)
        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        layer?.cornerRadius = MistKit.Radius.input
        layer?.cornerCurve = .continuous
        updateBorder()
        registerForDraggedTypes(ClaudeCodeImageNormalizer.pasteboardTypes)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private(set) var isDropTarget = false

    /// Outlines the card in the theme color while an attachment is dragged over the composer.
    func setDropTarget(_ highlighted: Bool) {
        guard highlighted != isDropTarget else { return }
        isDropTarget = highlighted
        updateBorder()
    }
    private func updateBorder() {
        if isDropTarget {
            layer?.borderWidth = 2
            phiLayer?.setBorderColor(.themeColor)
        } else {
            layer?.borderWidth = 0
        }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepts = acceptsAttachments?() == true
        setDropTarget(accepts)
        return accepts ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { setDropTarget(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { setDropTarget(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        setDropTarget(false)
        return onDrop?(sender.draggingPasteboard) ?? false
    }
}
