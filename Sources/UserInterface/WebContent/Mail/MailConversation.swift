import MistMailCore
import Foundation

struct MailConversation: Equatable {
    let key: MailConversationKey
    let messages: [MailMessageSummary]
    var memberCount: Int?

    var latest: MailMessageSummary { messages[0] }
    var date: Date { latest.date }
    var isUnread: Bool { messages.contains { !$0.flags.contains(MailFlags.seen) } }
    var isFlagged: Bool { messages.contains { $0.flags.contains(MailFlags.flagged) } }
    var hasAttachments: Bool { messages.contains(where: \.hasAttachments) }
    var size: Int { memberCount ?? messages.count }

    static func group(_ messages: [MailMessageSummary], grouped: Bool) -> [MailConversation] {
        let groups = Dictionary(grouping: messages) { MailConversationKey($0, grouped: grouped) }
        return groups.map { MailConversation(key: $0.key, messages: $0.value.sorted(by: newestFirst)) }
            .sorted { newestFirst($0.latest, $1.latest) }
    }

    static func newestFirst(_ first: MailMessageSummary, _ second: MailMessageSummary) -> Bool {
        (first.date, first.id.uuidString) > (second.date, second.id.uuidString)
    }
}
