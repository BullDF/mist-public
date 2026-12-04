import AppKit
import MistMailCore
import WebKit
import XCTest
@testable import Phi

@MainActor
final class MailConversationReaderTests: XCTestCase {
    private func withReader(_ check: (MailReaderViewController, [MailMessageSummary]) async throws -> Void) async throws {
        let source = FixtureMailPageDataSource()
        let model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let row = try XCTUnwrap(model.conversations.first { $0.size == 4 })
        let members = try await source.conversation(containing: row.latest.id, scope: model.mailboxIDs)
        let reader = MailReaderViewController(model: model)
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = reader
        window.setContentSize(NSSize(width: 660, height: 360))
        defer {
            reader.show(nil, scope: [], focus: nil)
            window.close()
        }
        reader.show(row, scope: model.mailboxIDs, focus: nil)
        for _ in 0..<250 {
            reader.view.layoutSubtreeIfNeeded()
            if reader.cards.count == 4, reader.cards.allSatisfy(\.bodyReady) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(reader.cards.count, 4)
        XCTAssertTrue(reader.cards.allSatisfy(\.bodyReady))
        try await check(reader, members)
    }

    func testStackedCardsShowMailboxAndSizeToDocument() async throws {
        try await withReader { reader, members in
            XCTAssertEqual(reader.cards.map { $0.message.id }, members.map(\.id))
            XCTAssertTrue(zip(members, members.dropFirst()).allSatisfy { $0.date >= $1.date })
            let sent = try XCTUnwrap(reader.model.state.mailboxes.first { $0.accountID == members[0].accountID && $0.role == .sent })
            let sentCard = try XCTUnwrap(reader.cards.first { $0.message.mailboxID == sent.id })
            XCTAssertTrue(sentCard.timestamp.stringValue.hasSuffix(" · " + MailPresentation.mailboxName(sent)))
            for card in reader.cards {
                reader.view.layoutSubtreeIfNeeded()
                let value = try await card.webView.callAsyncJavaScript("return document.documentElement.scrollHeight",
                    arguments: [:], in: nil, contentWorld: .defaultClient)
                let height = try XCTUnwrap(value as? Double)
                XCTAssertGreaterThan(height, 1)
                XCTAssertEqual(card.webView.frame.height, height, accuracy: 1)
            }
            let clip = reader.scrollView.contentView
            let document = try XCTUnwrap(reader.scrollView.documentView)
            XCTAssertGreaterThan(document.bounds.height, clip.bounds.height)
            document.scrollToVisible(NSRect(x: 0, y: document.bounds.maxY - 12, width: 1, height: 1))
            XCTAssertGreaterThan(clip.bounds.minY, 0)
        }
    }

    func testQuoteToggleShowsAndHidesHTMLAndPlainHistoryAndResizesCards() async throws {
        try await withReader { reader, _ in
            let checks = [(0, "blockquote[type=cite]"), (2, "div[style*='border-top']"), (3, "div.mist-quote")]
            XCTAssertTrue(reader.cards[1].quoteButton.isHiddenOrHasHiddenAncestor)
            for (index, selector) in checks {
                let card = reader.cards[index]
                let script = """
                    const node = document.querySelector(selector);
                    return !!node && node.getClientRects().length > 0;
                    """
                func quoteIsVisible() async throws -> Bool {
                    let result = try await card.webView.callAsyncJavaScript(script, arguments: ["selector": selector],
                                                                        in: nil, contentWorld: .defaultClient)
                    return try XCTUnwrap(result as? Bool)
                }
                reader.view.layoutSubtreeIfNeeded()
                let collapsedHeight = card.webView.frame.height
                let startsVisible = try await quoteIsVisible()
                XCTAssertFalse(startsVisible, selector)
                XCTAssertFalse(card.quoteButton.isHiddenOrHasHiddenAncestor, selector)
                XCTAssertEqual(card.quoteButton.accessibilityLabel(), MailStrings.showQuotedText)
                card.quoteButton.onClick?()
                for _ in 0..<100 {
                    reader.view.layoutSubtreeIfNeeded()
                    if card.webView.frame.height > collapsedHeight { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                let expanded = try await quoteIsVisible()
                XCTAssertTrue(expanded, selector)
                XCTAssertGreaterThan(card.webView.frame.height, collapsedHeight, selector)
                XCTAssertEqual(card.quoteButton.accessibilityLabel(), MailStrings.hideQuotedText)
                card.quoteButton.onClick?()
                for _ in 0..<100 {
                    reader.view.layoutSubtreeIfNeeded()
                    if card.webView.frame.height <= collapsedHeight + 1 { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                let collapsed = try await quoteIsVisible()
                XCTAssertFalse(collapsed, selector)
                XCTAssertEqual(card.webView.frame.height, collapsedHeight, accuracy: 1, selector)
            }
        }
    }
}
