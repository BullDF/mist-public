// Copyright 2026 Phinomenon Inc.
//
// Use of this source code is governed by an Apache license that can be
// found in the LICENSE file.

import AppKit

// MARK: - ThemedColor Extensions for Mapper Conversion

public extension ThemedColor {
    /// Converts the themed color into an optional `NSColor` mapper.
    var nsColorMapper: Mapper<NSColor?> {
        Mapper { theme, appearance in
            self.resolver(theme, appearance)
        }.optional
    }
    
    /// Converts the themed color into an optional `CGColor` mapper.
    var cgColorMapperOptional: Mapper<CGColor?> {
        Mapper { theme, appearance in
            self.resolver(theme, appearance).cgColor
        }.optional
    }
}

// MARK: - NSView as ThemeSource

extension NSView: ThemeSource {
    /// Subscribes to theme and appearance changes.
    public func subscribe(_ action: @escaping (Theme, Appearance) -> Void) -> AnyObject {
        return _subscribeToThemeChanges(action)
    }
    
    /// Current appearance resolved from `effectiveAppearance`.
    public var currentAppearance: Appearance {
        themeStateProvider.currentAppearance
    }
    
    /// Theme binder that uses this view as its source.
    public var phi: Phi<NSView> {
        get { Phi(self, self) }
        set {}
    }
    
    /// Convenience access to the layer binder.
    public var phiLayer: Phi<CALayer>? {
        guard let layer = layer else { return nil }
        return layer.phi(source: self)
    }
}

// MARK: - NSApplication as ThemeSource

extension NSApplication: ThemeSource {
    /// Subscribes to theme and appearance changes.
    public func subscribe(_ action: @escaping (Theme, Appearance) -> Void) -> AnyObject {
        return _subscribeToThemeChanges(action)
    }
    
    /// Current appearance resolved from `effectiveAppearance`.
    public var currentAppearance: Appearance {
        ThemeManager.shared.currentAppearance
    }
    
    /// Whether the current appearance is dark.
    @objc public var isDarkMode: Bool {
        currentAppearance.isDark
    }
}

// MARK: - Private Subscription Helpers

private final class ViewThemeObservation {
    private weak var view: NSView?
    private let action: (Theme, Appearance) -> Void
    private weak var currentProvider: ThemeStateProvider?
    private var providerSubscription: AnyObject?
    private var appearanceObservation: NSKeyValueObservation?
    private var windowObservation: NSKeyValueObservation?
    
    init(view: NSView, action: @escaping (Theme, Appearance) -> Void) {
        self.view = view
        self.action = action
        
        bindProviderIfNeeded()
        emitCurrentState()
        
        if #available(macOS 10.14, *) {
            appearanceObservation = view.observe(\.effectiveAppearance, options: [.old, .new]) { [weak self] _, change in
                guard let self, change.oldValue != change.newValue else { return }
                self.bindProviderIfNeeded()
                self.emitCurrentState()
            }
        }
        
        windowObservation = view.observe(\.window, options: [.old, .new]) { [weak self] _, change in
            guard let self else { return }
            let oldWindow = change.oldValue ?? nil
            let newWindow = change.newValue ?? nil
            if oldWindow === newWindow {
                return
            }
            self.bindProviderIfNeeded()
            // A view leaving its window keeps that window's colors; it takes the current state when attached again.
            if newWindow != nil { self.emitCurrentState() }
        }
    }

    /// A view outside any window would fall back to `ThemeManager.shared`, whose KVO subscriptions slow with every
    /// one alive app-wide, so it holds none: views themed before joining a window would each pay that twice.
    private func bindProviderIfNeeded() {
        guard let view else { return }
        let provider = view.themeStateProvider
        guard view.window != nil || provider !== ThemeManager.shared else {
            currentProvider = nil
            providerSubscription = nil
            return
        }
        guard currentProvider !== provider else { return }

        currentProvider = provider
        providerSubscription = provider.subscribe { [weak self] _, _ in
            self?.emitCurrentState()
        }
    }
    
    private func emitCurrentState() {
        guard let view else { return }
        let provider = view.themeStateProvider
        action(provider.currentTheme, provider.currentAppearance)
    }
}

private extension NSView {
    func _subscribeToThemeChanges(_ action: @escaping (Theme, Appearance) -> Void) -> AnyObject {
        ViewThemeObservation(view: self, action: action)
    }
}

private extension NSApplication {
    func _subscribeToThemeChanges(_ action: @escaping (Theme, Appearance) -> Void) -> AnyObject {
        let manager = ThemeManager.shared
        
        // Apply the current state immediately.
        action(manager.currentTheme, manager.currentAppearance)
        
        var observations: [AnyObject] = []
        
        if #available(macOS 10.14, *) {
            let appearanceObs = observe(\.effectiveAppearance, options: [.old, .new]) { _, change in
                guard change.oldValue != change.newValue else { return }
                action(manager.currentTheme, self.currentAppearance)
            }
            observations.append(appearanceObs)
        }
        
        let providerSubscription = manager.subscribe { theme, _ in
            action(theme, self.currentAppearance)
        }
        observations.append(providerSubscription)
        
        return CompoundObservation(observations)
    }
}

// MARK: - NSTextField Phi Extensions

public extension Phi where Base: NSTextField {
    /// Sets the text color from a themed color.
    func setTextColor(_ value: ThemedColor) {
        self[\.textColor] = value.nsColorMapper
    }
    
    /// Raw mapper access for `textColor`.
    var textColor: Mapper<NSColor?>? {
        get { self[\.textColor] }
        nonmutating set { self[\.textColor] = newValue }
    }
    
}

// MARK: - NSButton Phi Extensions

public extension Phi where Base: NSButton {
    /// Sets the content tint color from a themed color.
    func setContentTintColor(_ value: ThemedColor) {
        self[\.contentTintColor] = value.nsColorMapper
    }
    
    /// Sets the content tint color from an optional mapper.
    func setContentTintColor(_ value: Mapper<NSColor?>) {
        self[\.contentTintColor] = value
    }
    
}

// MARK: - NSImageView Phi Extensions

public extension Phi where Base: NSImageView {
    /// Sets the content tint color from a themed color.
    func setContentTintColor(_ value: ThemedColor) {
        self[\.contentTintColor] = value.nsColorMapper
    }
    
}

// MARK: - CALayer Phi Extensions

public extension Phi where Base: CALayer {
    /// Sets the background color from a themed color.
    func setBackgroundColor(_ value: ThemedColor) {
        self[\.backgroundColor] = value.cgColorMapperOptional
    }

    /// Sets the border color from a themed color.
    func setBorderColor(_ value: ThemedColor) {
        self[\.borderColor] = value.cgColorMapperOptional
    }
    
    /// Raw mapper access for `backgroundColor`.
    var backgroundColor: Mapper<CGColor?>? {
        get { self[\.backgroundColor] }
        nonmutating set { self[\.backgroundColor] = newValue }
    }
    
    /// Raw mapper access for `borderColor`.
    var borderColor: Mapper<CGColor?>? {
        get { self[\.borderColor] }
        nonmutating set { self[\.borderColor] = newValue }
    }
    
}

// MARK: - Theme Color Swatch

extension NSImage {
    /// Small rounded-square swatch filled with a built-in theme's accent color,
    /// for the leading image of the Space "Change Theme" menu items. Mirrors
    /// `NSImage.tabGroupColorSwatch`; the lazy `drawingHandler` lets the theme
    /// color resolve against the menu's current appearance on each redraw.
    ///
    /// Selection is shown by the menu itself (the Picker's check mark), so the
    /// swatch is just the solid theme color.
    static func themeColorSwatch(for theme: Theme,
                                 size: NSSize = NSSize(width: 12, height: 12),
                                 cornerRadius: CGFloat = 3) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            let isDark = NSAppearance.currentDrawing()
                .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let appearance: Appearance = isDark ? .dark : .light
            let isPure = theme == .pure
            let color = isPure ? NSColor.white : theme.color(for: .themeColor, appearance: appearance)
            // Match `tabGroupColorSwatch`: fill the full rect (no inset) so the
            // theme swatch is exactly the same size/shape as the tab-group one.
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            color.setFill()
            path.fill()
            if isPure {  // the white swatch needs a faint edge to read
                let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                                          xRadius: cornerRadius, yRadius: cornerRadius)
                NSColor.black.withAlphaComponent(0.12).setStroke()
                border.lineWidth = 1
                border.stroke()
            }
            return true
        }
    }
}
