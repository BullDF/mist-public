import Foundation

public struct MailConversationKey: Hashable, Sendable {
    public let accountID: UUID
    public let threadKey: String

    public init(accountID: UUID, threadKey: String) {
        self.accountID = accountID
        self.threadKey = threadKey
    }

    public init(_ message: MailMessageSummary, grouped: Bool = true) {
        self.init(accountID: message.accountID,
                  threadKey: (grouped ? message.threadKey : nil) ?? MailThreading.rowKey(message.id))
    }
}

enum MailThreading {
    static func normalize(_ messageID: String) -> String {
        messageID.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>"))).lowercased()
    }

    static func rowKey(_ id: UUID) -> String { "uuid:" + id.uuidString }

    static func key(for message: MailRemoteMessage, id: UUID) -> String {
        if let gmailID = message.gmailThreadID { return "gm:" + gmailID }
        for header in [message.references.first, message.inReplyTo, message.messageID].compactMap({ $0 }) {
            let identifier = normalize(header)
            if !identifier.isEmpty { return "id:" + identifier }
        }
        return rowKey(id)
    }

    static func members(_ records: [StoredMessage], roles: [UUID: MailboxRole], scope: Set<UUID>) -> [StoredMessage] {
        var preferred: [String: (index: Int, priority: Int)] = [:]
        for (index, record) in records.enumerated() {
            let role = roles[record.mailboxID]
            let inScope = scope.contains(record.mailboxID)
            guard role != .drafts, !record.remote.flags.contains(MailFlags.draft),
                  inScope || (role != .trash && role != .junk) else { continue }
            let key = record.remote.gmailMessageID.map { "gm:" + $0 }
                ?? record.remote.messageID.map(normalize).flatMap { $0.isEmpty ? nil : "id:" + $0 }
                ?? rowKey(record.id)
            let priority = inScope ? 2 : (role == .inbox ? 1 : 0)
            if let current = preferred[key], current.priority >= priority { continue }
            preferred[key] = (index, priority)
        }
        return preferred.values.map(\.index).sorted().map { records[$0] }
    }
}

extension MailEngine {
    public func conversation(containing messageID: UUID, scope mailboxIDs: [UUID]) throws -> [MailMessageSummary] {
        let message = try store.message(messageID)
        let key = MailConversationKey(accountID: message.accountID, threadKey: message.threadKey)
        let roles = try mailboxRoles()
        return MailThreading.members(try store.conversationRecords(key), roles: roles, scope: Set(mailboxIDs)).map(\.summary)
    }

    public func conversationSizes(_ keys: [MailConversationKey], scope mailboxIDs: [UUID]) throws -> [MailConversationKey: Int] {
        let roles = try mailboxRoles(), scope = Set(mailboxIDs)
        var sizes: [MailConversationKey: Int] = [:]
        for (accountID, keys) in Dictionary(grouping: Set(keys), by: \.accountID) {
            for start in stride(from: 0, to: keys.count, by: 400) {
                let batch = keys[start..<min(start + 400, keys.count)]
                let records = try store.conversationRecords(accountID: accountID, keys: batch.map(\.threadKey))
                let threads = Dictionary(grouping: records, by: \.threadKey)
                for key in batch {
                    sizes[key] = MailThreading.members(threads[key.threadKey] ?? [], roles: roles, scope: scope).count
                }
            }
        }
        return sizes
    }

    /// The mailbox list's copies, including members beyond its current page.
    public func conversationMessages(_ key: MailConversationKey, in mailboxIDs: [UUID]) throws -> [MailMessageSummary] {
        let scope = Set(mailboxIDs)
        return try store.conversationRecords(key).filter { scope.contains($0.mailboxID) }.map(\.summary)
    }

    private func mailboxRoles() throws -> [UUID: MailboxRole] {
        try store.mailboxes().reduce(into: [:]) { $0[$1.id] = $1.role }
    }

    public func loadConversation(containing messageID: UUID) async throws -> Bool {
        let message = try store.message(messageID)
        let account = try account(message.accountID)
        let key = MailConversationKey(accountID: account.id, threadKey: message.threadKey)
        let mailboxes = try store.mailboxes(accountID: account.id)
        let roles: [MailboxRole] = account.isGmail ? [.all] : [.sent, .inbox, .archive]
        let searchBoxes = roles.flatMap { role in mailboxes.filter { $0.role == role } }
        guard !searchBoxes.isEmpty else { return false }
        let mailboxRoles = mailboxes.reduce(into: [UUID: MailboxRole]()) { $0[$1.id] = $1.role }
        let members = MailThreading.members(try store.conversationRecords(key), roles: mailboxRoles, scope: [message.mailboxID])
        let references = members.flatMap { $0.remote.references + [$0.remote.inReplyTo].compactMap { $0 } }
        guard !references.isEmpty else { return false }
        var knownIDs = Set(try store.db.rows("SELECT message_id FROM messages WHERE account_id=? AND message_id IS NOT NULL",
                                            [.text(account.id.uuidString)]).compactMap { $0["message_id"]?.string.map(MailThreading.normalize) })
        var remaining = 20
        var inserted = false
        for rawID in references {
            let id = MailThreading.normalize(rawID)
            guard !id.isEmpty, knownIDs.insert(id).inserted else { continue }
            for box in searchBoxes {
                guard remaining > 0, !Task.isCancelled else { return inserted }
                remaining -= 1
                guard let hits = try? await storeServerHits(.header("Message-ID", rawID), mailbox: box.id) else { continue }
                inserted = inserted || hits.inserted
                if !hits.records.isEmpty { break }
            }
        }
        return inserted
    }
}
