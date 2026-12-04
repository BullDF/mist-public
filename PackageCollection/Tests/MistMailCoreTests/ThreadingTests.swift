import XCTest
@testable import MistMailCore

final class ThreadingTests: XCTestCase {
    func testKeysUseHeadersInPriorityOrder() {
        let id = UUID()
        var message = MailRemoteMessage(uid: 1, messageID: "<Me@example.com>", inReplyTo: "<Parent@example.com>",
                                        references: [" <Root@EXAMPLE.COM> ", "<Other@example.com>"], gmailThreadID: "123")
        XCTAssertEqual(MailThreading.key(for: message, id: id), "gm:123")
        message.gmailThreadID = nil
        XCTAssertEqual(MailThreading.key(for: message, id: id), "id:root@example.com")
        message.references = []
        XCTAssertEqual(MailThreading.key(for: message, id: id), "id:parent@example.com")
        message.inReplyTo = nil
        XCTAssertEqual(MailThreading.key(for: message, id: id), "id:me@example.com")
        message.messageID = nil
        XCTAssertEqual(MailThreading.key(for: message, id: id), "uuid:" + id.uuidString)
    }

    func testVersionTwoBackfillsThreadKey() throws {
        let fixture = EngineFixture()
        let account = MailAccount(config: testConfig()), id = UUID()
        let box = Mailbox(accountID: account.id, name: "INBOX", role: .inbox)
        do {
            let store = try MailStore(base: fixture.base)
            try store.save(account)
            try store.save(box)
            try store.save(StoredMessage(id: id, accountID: account.id, mailboxID: box.id,
                                         remote: .init(uid: 1, messageID: "<Root@example.com>")))
            try store.db.execute("DROP INDEX messages_thread")
            try store.db.execute("ALTER TABLE messages DROP COLUMN thread_key")
            try store.db.execute("DROP INDEX messages_message_key")
            try store.db.execute("ALTER TABLE messages DROP COLUMN message_key")
            try store.db.execute("DROP TABLE thread_links")
            try store.db.execute("PRAGMA user_version=2")
        }
        let store = try MailStore(base: fixture.base)
        XCTAssertEqual(try store.db.rows("PRAGMA user_version").first?["user_version"]?.int, 4)
        XCTAssertEqual(try store.db.rows("SELECT thread_key FROM messages").first?["thread_key"]?.string, "id:root@example.com")
        XCTAssertEqual(try store.message(id).summary.threadKey, "id:root@example.com")
    }

    /// Webmail replies that carry In-Reply-To but no References, saved in every order, end in one conversation.
    func testRepliesNamingOnlyTheirParentJoinItsConversationInAnyOrder() throws {
        let account = MailAccount(config: testConfig())
        let chain: [MailRemoteMessage] = [
            .init(uid: 1, messageID: "<root@example.com>", date: Date(timeIntervalSince1970: 1)),
            .init(uid: 2, messageID: "<a@example.com>", inReplyTo: "<root@example.com>", date: Date(timeIntervalSince1970: 2)),
            .init(uid: 3, messageID: "<b@example.com>", references: ["<a@example.com>"], date: Date(timeIntervalSince1970: 3)),
            .init(uid: 4, messageID: "<c@example.com>", inReplyTo: "<B@example.com>", date: Date(timeIntervalSince1970: 4))]
        for order in [[0, 1, 2, 3], [3, 2, 1, 0], [3, 0, 2, 1]] {
            let fixture = EngineFixture(), store = try MailStore(base: fixture.base)
            try store.save(account)
            let inbox = Mailbox(accountID: account.id, name: "INBOX", role: .inbox), sent = Mailbox(accountID: account.id, name: "Sent", role: .sent)
            try store.save(inbox); try store.save(sent)
            var ids: [UUID] = []
            for index in order {
                let message = StoredMessage(id: UUID(), accountID: account.id, mailboxID: index % 2 == 0 ? inbox.id : sent.id, remote: chain[index])
                try store.save(message); ids.append(message.id)
            }
            let keys = Set(try ids.map { try store.message($0).summary.threadKey })
            XCTAssertEqual(keys.count, 1, "order \(order)")
            XCTAssertEqual(Set(try store.db.rows("SELECT thread_key FROM messages").compactMap { $0["thread_key"]?.string }), keys, "order \(order)")
            XCTAssertEqual(try store.conversationRecords(.init(accountID: account.id, threadKey: keys.first!!)).count, 4, "order \(order)")
        }
    }

    func testVersionThreeReplaysSplitThreads() throws {
        let fixture = EngineFixture()
        let account = MailAccount(config: testConfig()), box = Mailbox(accountID: account.id, name: "INBOX", role: .inbox)
        let root = StoredMessage(id: UUID(), accountID: account.id, mailboxID: box.id,
                                 remote: .init(uid: 1, messageID: "<root@example.com>", date: Date(timeIntervalSince1970: 1)))
        let reply = StoredMessage(id: UUID(), accountID: account.id, mailboxID: box.id,
                                  remote: .init(uid: 2, messageID: "<reply@example.com>", references: ["<root@example.com>"], date: Date(timeIntervalSince1970: 2)))
        let webmail = StoredMessage(id: UUID(), accountID: account.id, mailboxID: box.id,
                                    remote: .init(uid: 3, messageID: "<webmail@example.com>", inReplyTo: "<reply@example.com>", date: Date(timeIntervalSince1970: 3)))
        do {
            let store = try MailStore(base: fixture.base)
            try store.save(account); try store.save(box)
            for message in [root, reply, webmail] { try store.save(message) }
            // Version 3 stored each message's own-header key, in the column and nowhere in the payload.
            for message in [root, reply, webmail] {
                var payload = try store.message(message.id); payload.resolvedThreadKey = nil
                try store.db.execute("UPDATE messages SET thread_key=?,payload=? WHERE id=?",
                                     [.text(MailThreading.key(for: message.remote, id: message.id)), .blob(try JSONEncoder().encode(payload)), .text(message.id.uuidString)])
            }
            try store.db.execute("DROP INDEX messages_message_key")
            try store.db.execute("ALTER TABLE messages DROP COLUMN message_key")
            try store.db.execute("DROP TABLE thread_links")
            try store.db.execute("PRAGMA user_version=3")
        }
        let store = try MailStore(base: fixture.base)
        XCTAssertEqual(try store.db.rows("PRAGMA user_version").first?["user_version"]?.int, 4)
        let keys = try [root, reply, webmail].map { try store.message($0.id).summary.threadKey }
        XCTAssertEqual(keys, Array(repeating: "id:root@example.com", count: 3))
        XCTAssertEqual(Set(try store.db.rows("SELECT thread_key FROM messages").compactMap { $0["thread_key"]?.string }), ["id:root@example.com"])
    }

    func testMembershipPrefersScopedCopiesAndExcludesDraftsAndHiddenMessages() async throws {
        let fixture = EngineFixture(), store = try MailStore(base: fixture.base)
        let account = MailAccount(config: testConfig(), isGmail: true)
        try store.save(account)
        func add(_ role: MailboxRole, _ date: Int, _ gmailID: String, flags: Set<String> = [], hidden: Bool = false) throws -> StoredMessage {
            let box = Mailbox(accountID: account.id, name: role.rawValue, role: role)
            try store.save(box)
            let message = StoredMessage(id: UUID(), accountID: account.id, mailboxID: box.id,
                                        remote: .init(uid: 1, date: Date(timeIntervalSince1970: Double(date)),
                                                      flags: flags, gmailMessageID: gmailID, gmailThreadID: "123"), hidden: hidden)
            try store.save(message)
            return message
        }
        let inbox = try add(.inbox, 2, "one")
        let archive = try add(.archive, 2, "one")
        let sent = try add(.sent, 3, "two")
        let trash = try add(.trash, 4, "three")
        let junk = try add(.junk, 8, "junk")
        let draft = try add(.drafts, 5, "four")
        let flaggedDraft = try add(.all, 6, "five", flags: [MailFlags.draft])
        let hidden = try add(.flagged, 7, "six", hidden: true)
        let engine = try fixture.engine()
        let scoped = try await engine.conversation(containing: inbox.id, scope: [archive.mailboxID, draft.mailboxID, flaggedDraft.mailboxID, hidden.mailboxID])
        XCTAssertEqual(scoped.map(\.id), [sent.id, archive.id])
        let preferred = try await engine.conversation(containing: inbox.id, scope: [trash.mailboxID])
        XCTAssertEqual(preferred.map(\.id), [trash.id, sent.id, inbox.id])
        let sizes = try await engine.conversationSizes([MailConversationKey(inbox.summary)], scope: [junk.mailboxID])
        XCTAssertEqual(sizes[MailConversationKey(inbox.summary)], 3)
    }

    func testLoadConversationSearchesGmailAllMailAndCapsLookups() async throws {
        let fixture = EngineFixture(), engine = try fixture.engine()
        let root = "<root@example.com>"
        let references = [root] + (1...25).map { "<missing\($0)@example.com>" }
        await fixture.server.setGmail()
        await fixture.server.put(.init(uid: 1, messageID: "<reply@example.com>", references: references,
                                       gmailMessageID: "reply", gmailThreadID: "123"))
        await fixture.server.put(.init(uid: 1, messageID: root, gmailMessageID: "root", gmailThreadID: "123"), in: "All Mail")
        let account = try await engine.addAccount(testConfig(), password: "secret")
        try await engine.refresh(accountID: account.id)
        let messages = try await engine.messages(in: .unifiedInbox)
        let reply = try XCTUnwrap(messages.first)
        let loaded = try await engine.loadConversation(containing: reply.id)
        XCTAssertTrue(loaded)
        let members = try await engine.conversation(containing: reply.id, scope: [reply.mailboxID])
        XCTAssertEqual(Set(members.compactMap(\.gmailMessageID)), ["root", "reply"])
        let boxes = try await engine.mailboxes(accountID: account.id)
        XCTAssertEqual(members.first { $0.gmailMessageID == "root" }?.mailboxID, boxes.first { $0.role == .all }?.id)
        let searches = await fixture.server.headerSearches
        XCTAssertEqual(searches, Array(references.prefix(20)))
    }

    func testLoadConversationFindsAnOlderReferenceInSent() async throws {
        let fixture = EngineFixture(), engine = try fixture.engine()
        let root = "<Root@example.com>"
        await fixture.server.put(.init(uid: 1, messageID: root, date: Date().addingTimeInterval(-180 * 86400)), in: "Sent")
        await fixture.server.put(.init(uid: 1, messageID: "<reply@example.com>", inReplyTo: root))
        let account = try await engine.addAccount(testConfig(), password: "secret")
        try await engine.refresh(accountID: account.id)
        let messages = try await engine.messages(in: .unifiedInbox)
        let reply = try XCTUnwrap(messages.first)
        let loaded = try await engine.loadConversation(containing: reply.id)
        XCTAssertTrue(loaded)
        let members = try await engine.conversation(containing: reply.id, scope: [reply.mailboxID])
        let sent = try await engine.messages(in: .unifiedRole(.sent))
        XCTAssertEqual(members.map(\.id), [reply.id] + sent.map(\.id))
        XCTAssertEqual(members.count, 2)
        let searches = await fixture.server.headerSearches
        XCTAssertEqual(searches, [root])
    }
}
