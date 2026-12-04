import AppKit
import XCTest
@testable import Phi

@MainActor
final class ViewThemeObservationTests: XCTestCase {
    private func otherThemes(than current: Theme) throws -> (Theme, Theme) {
        let themes = ThemeManager.shared.registeredThemes.values.filter { $0.id != current.id }.sorted { $0.id < $1.id }
        guard themes.count >= 2 else { throw XCTSkip("Needs two registered themes besides the current one") }
        return (themes[0], themes[1])
    }

    private func context(_ theme: Theme) -> BrowserThemeContext {
        BrowserThemeContext(configuration: BrowserThemeConfiguration(
            currentTheme: theme, userAppearanceChoice: .dark, mirrorsSharedTheme: false, mirrorsSharedAppearance: false))
    }

    private func window(_ root: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        return window
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    func testBindingMadeOutsideAWindowFollowsTheWindowContextOnlyWhileAttached() throws {
        let saved = ThemeManager.shared.currentTheme
        defer { ThemeManager.shared.currentTheme = saved }
        let (first, second) = try otherThemes(than: saved)
        let windowContext = context(first)
        let root = NSView()
        root.subtreeThemeSource = windowContext
        let window = window(root)
        defer { window.close() }

        let view = NSView()
        var seen: [String] = []
        _ = view.phi.subscribe { theme, _ in seen.append(theme.id) }
        XCTAssertEqual(seen.last, saved.id)

        root.addSubview(view)
        XCTAssertEqual(seen.last, windowContext.currentTheme.id)
        windowContext.setTheme(second)
        settle()
        XCTAssertEqual(seen.last, windowContext.currentTheme.id)

        view.removeFromSuperview()
        settle()
        let detached = seen
        windowContext.setTheme(first)
        ThemeManager.shared.currentTheme = second
        settle()
        XCTAssertEqual(seen, detached)

        root.addSubview(view)
        XCTAssertEqual(seen.last, windowContext.currentTheme.id)
    }

    func testBindingOutsideAnyWindowIgnoresGlobalThemeChanges() throws {
        let saved = ThemeManager.shared.currentTheme
        defer { ThemeManager.shared.currentTheme = saved }
        let (first, _) = try otherThemes(than: saved)
        let label = NSTextField(labelWithString: "Label")
        label.phi.setTextColor(.textPrimary)
        var seen: [String] = []
        _ = label.phi.subscribe { theme, _ in seen.append(theme.id) }
        XCTAssertEqual(seen, [saved.id])

        ThemeManager.shared.currentTheme = first
        settle()
        XCTAssertEqual(seen, [saved.id])
    }

    func testBindingOutsideAnyWindowFollowsAnAncestorThemeSource() throws {
        let saved = ThemeManager.shared.currentTheme
        let (first, second) = try otherThemes(than: saved)
        let source = context(first)
        let container = NSView()
        container.subtreeThemeSource = source
        let view = NSView()
        container.addSubview(view)
        var seen: [String] = []
        _ = view.phi.subscribe { theme, _ in seen.append(theme.id) }
        XCTAssertEqual(seen.last, source.currentTheme.id)

        source.setTheme(second)
        settle()
        XCTAssertEqual(seen.last, source.currentTheme.id)
    }

    func testBindingInAWindowWithoutAContextFollowsTheGlobalTheme() throws {
        let saved = ThemeManager.shared.currentTheme
        defer { ThemeManager.shared.currentTheme = saved }
        let (first, _) = try otherThemes(than: saved)
        let root = NSView()
        let window = window(root)
        defer { window.close() }
        let view = NSView()
        root.addSubview(view)
        var seen: [String] = []
        _ = view.phi.subscribe { theme, _ in seen.append(theme.id) }

        ThemeManager.shared.currentTheme = first
        settle()
        XCTAssertEqual(seen.last, first.id)
    }
}
