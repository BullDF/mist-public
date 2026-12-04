import MistMailCore
import XCTest
@testable import Phi

@MainActor
final class MailPageModelTests: XCTestCase {
    func testDeletingSelectedMessageSelectsNextThenUndoReselectsAndRedoRemovesIt() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let first = try XCTUnwrap(model.messages.first), next = model.conversations[1].key
        model.selectMessage(first.id)
        let delete = model.perform(.delete)
        XCTAssertEqual(model.selection, next)
        await delete?.value
        XCTAssertFalse(model.messages.contains { $0.id == first.id })
        let state = try await source.snapshot(), trash = try XCTUnwrap(state.mailboxes.first { $0.accountID == first.accountID && $0.role == .trash })
        let deleted = try await source.messages(in: .mailbox(trash.id), before: nil, limit: 200)
        XCTAssertTrue(deleted.contains { $0.id == first.id })
        XCTAssertTrue(model.canUndo)
        await model.undo()
        XCTAssertEqual(model.selection, MailConversationKey(first))
        XCTAssertTrue(model.messages.contains { $0.id == first.id })
        XCTAssertTrue(model.canRedo)
        await model.redo()
        XCTAssertEqual(model.selection, next)
        XCTAssertFalse(model.messages.contains { $0.id == first.id })
        XCTAssertTrue(model.canUndo)
        XCTAssertFalse(model.canRedo)
    }

    func testOpeningUnreadConversationMarksEveryMemberReadWithoutUndo() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let conversation = try XCTUnwrap(model.conversations.first { $0.size == 4 })
        let members = try await source.conversation(containing: conversation.latest.id, scope: model.mailboxIDs)
        let reader = MailReaderViewController(model: model)
        reader.show(conversation, scope: model.mailboxIDs, focus: nil)
        var unread = members.map(\.id)
        for _ in 0..<100 where !unread.isEmpty {
            var remaining: [UUID] = []
            for id in unread {
                let message = try await source.summary(id)
                if !message.flags.contains(MailFlags.seen) { remaining.append(id) }
            }
            unread = remaining
            if !unread.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        }
        XCTAssertTrue(unread.isEmpty)
        XCTAssertFalse(model.canUndo)
        XCTAssertFalse(model.canRedo)
    }

    func testNewActionClearsRedoAndRedoPreservesOlderEntries() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let first = model.messages[0], second = model.messages[1]
        await model.perform(.seen(true), message: first).value
        await model.perform(.flagged(true), message: second).value
        await model.undo()
        await model.undo()
        await model.redo()
        XCTAssertTrue(model.canRedo)
        XCTAssertTrue(model.canUndo)
        await model.perform(.seen(false), message: second).value
        XCTAssertFalse(model.canRedo)
    }

    func testFailedOperationDropsItsUndoEntry() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        model.start()
        for _ in 0..<100 where !model.didStart { try await Task.sleep(for: .milliseconds(5)) }
        let message = try XCTUnwrap(model.messages.first)
        await model.perform(.flagged(false), message: message).value
        XCTAssertTrue(model.canUndo)
        try await source.failAction(XCTUnwrap(source.lastOperationID))
        for _ in 0..<100 where model.canUndo { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(model.canUndo)
        XCTAssertNotNil(model.banner)
    }

    func testPermanentDeleteInTrashDoesNotRecordUndo() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let message = try XCTUnwrap(model.messages.first)
        _ = try await source.trash(message.id)
        let trashed = try await source.summary(message.id)
        await model.perform(.delete, message: trashed).value
        XCTAssertFalse(model.canUndo)
        XCTAssertFalse(model.canRedo)
    }

    func testUndoWithEmptyStackDoesNothing() async {
        let model = MailPageModel(source: FixtureMailPageDataSource(), defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let before = model.messages
        await model.undo()
        XCTAssertEqual(model.messages, before)
        XCTAssertNil(model.banner)
        XCTAssertFalse(model.canRedo)
    }

    func testUndoAndRedoMarkAllReadAfterChangingMailbox() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let unread = model.state.unread.unifiedInbox
        await model.markAllRead()
        XCTAssertEqual(model.state.unread.unifiedInbox, 0)
        model.selectMailbox(try XCTUnwrap(model.state.mailboxes.first { $0.role == .sent }).id.uuidString)
        await model.undo()
        let restored = try await source.snapshot()
        XCTAssertEqual(restored.unread.unifiedInbox, unread)
        await model.redo()
        XCTAssertEqual(model.state.unread.unifiedInbox, 0)
    }
    func testFixturePagesAreCursorOrderedAndHaveFrenchNestedMailboxes() async throws {
        let source = FixtureMailPageDataSource(), state = try await source.snapshot()
        let first = try await source.messages(in: .unifiedInbox, before: nil, limit: 200)
        let second = try await source.messages(in: .unifiedInbox, before: first.last.map(MailMessageCursor.init), limit: 200)
        XCTAssertEqual(first.count, 200); XCTAssertEqual(second.count, 40)
        XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: second.map(\.id)))
        XCTAssertTrue(state.mailboxes.contains { $0.displayName == "[Gmail]/Messages envoyés" })
        let nodes = MailboxTreeNode.build(state)
        XCTAssertEqual(nodes.first?.key, "unified")
        XCTAssertTrue(nodes.first { $0.accountID == state.accounts[0].id }!.children.contains { $0.title == "[Gmail]" && !$0.canSelect && !$0.children.isEmpty })
        XCTAssertTrue(nodes.first { $0.accountID == state.accounts[1].id }!.children.contains { $0.title == "Projects" && !$0.children.isEmpty })
    }
    func testSeparateModelsShareDataButKeepTheirOwnMessageSelection() async throws {
        let source = FixtureMailPageDataSource(), defaults = makeTestDefaults().defaults
        let first = MailPageModel(source: source, defaults: defaults), second = MailPageModel(source: source, defaults: defaults)
        await first.reloadState(); await first.reloadMessages(); await second.reloadState(); await second.reloadMessages()
        let id = try XCTUnwrap(first.messages.first?.id)
        first.selectMessage(id)
        XCTAssertEqual(first.selection, first.conversations.first?.key); XCTAssertNil(second.selection)
        XCTAssertEqual(first.focusedMessageID, id)
        _ = try await source.perform(.seen(true), on: id)
        await second.reloadMessages()
        XCTAssertTrue(second.messages.first { $0.id == id }!.flags.contains(MailFlags.seen))
    }

    func testConversationGroupsInboxMembersAndReportsReaderSize() async throws {
        let model = MailPageModel(source: FixtureMailPageDataSource(), defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let rows = model.conversations.filter { $0.key.threadKey == FixtureMailPageDataSource.sampleThread }
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(row.messages.count, 2)
        XCTAssertEqual(row.size, 4)
        XCTAssertTrue(row.isUnread)
        XCTAssertTrue(row.isFlagged)
        let older = row.messages[1]
        model.selectMessage(older.id)
        XCTAssertEqual(model.selection, row.key)
        XCTAssertEqual(model.focusedMessageID, older.id)
    }

    func testDeletingConversationRemovesScopedMessagesAndUndoRestoresSelection() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        await model.reloadState(); await model.reloadMessages()
        let row = try XCTUnwrap(model.conversations.first { $0.size == 4 })
        model.selectConversation(row.key)
        await model.perform(.delete)?.value
        XCTAssertFalse(model.conversations.contains { $0.key == row.key })
        XCTAssertNotEqual(model.selection, row.key)
        let sent = try await source.messages(in: .unifiedRole(.sent), before: nil, limit: 10)
        XCTAssertTrue(sent.contains { MailConversationKey($0) == row.key })
        await model.undo()
        XCTAssertEqual(model.selection, row.key)
        XCTAssertEqual(model.selectedConversation?.messages, row.messages)
        XCTAssertFalse(model.canUndo)
        await model.redo()
        XCTAssertFalse(model.conversations.contains { $0.key == row.key })
    }

    func testDraftsStaySeparateAndOpenCompose() async throws {
        let defaults = makeTestDefaults().defaults
        defaults.set("unified:drafts", forKey: "mist.mail.selectedMailbox")
        let model = MailPageModel(source: FixtureMailPageDataSource(), defaults: defaults)
        await model.reloadState(); await model.reloadMessages()
        XCTAssertEqual(Set(model.messages.compactMap(\.threadKey)), [FixtureMailPageDataSource.sampleThread])
        XCTAssertEqual(model.conversations.count, 2)
        XCTAssertTrue(model.conversations.allSatisfy { $0.size == 1 })
        let row = try XCTUnwrap(model.conversations.first)
        model.selectMessage(row.latest.id)
        for _ in 0..<100 where model.compose == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(model.selection, row.key)
        XCTAssertEqual(model.compose?.draft.serverUID, row.latest.uid)
    }

    func testFailingOneConversationDeletePreservesUndoForTheOtherMember() async throws {
        let source = FixtureMailPageDataSource(), model = MailPageModel(source: source, defaults: makeTestDefaults().defaults)
        model.start()
        for _ in 0..<100 where !model.didStart { try await Task.sleep(for: .milliseconds(5)) }
        let row = try XCTUnwrap(model.conversations.first { $0.size == 4 })
        await model.perform(.delete, conversation: row)?.value
        try await source.failAction(XCTUnwrap(source.lastOperationID))
        for _ in 0..<100 where model.banner == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(model.banner)
        XCTAssertTrue(model.canUndo)
        await model.undo()
        XCTAssertEqual(model.selection, row.key)
        XCTAssertEqual(model.selectedConversation?.messages, row.messages)
    }

    func testSearchGroupsMatchingMessages() async throws {
        let model = MailPageModel(source: FixtureMailPageDataSource(), defaults: makeTestDefaults().defaults)
        await model.reloadState()
        model.setSearchQuery("Meeting notes")
        await model.reloadMessages()
        XCTAssertEqual(model.messages.count, 2)
        XCTAssertEqual(model.conversations.count, 1)
        XCTAssertEqual(model.conversations.first?.size, 4)
    }
}
