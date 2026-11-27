import Foundation

public extension RemoteNotification {
    /// A presentation-only run. The source, unread badge, local banners, and fetch cursor still use raw entries.
    struct ListRow {
        public let leading: RemoteNotification
        public private(set) var following: [RemoteNotification] = []

        fileprivate init(leading: RemoteNotification) {
            self.leading = leading
        }

        public var count: Int { 1 + following.count }

        public func isRead(beforeOrAt date: Date) -> Bool {
            // Grouping only accepts newest-first entries, so the lead is at least as new as any member.
            leading.createdAt <= date
        }

        fileprivate mutating func append(_ notification: RemoteNotification) {
            following.append(notification)
        }
    }

    /// Combines consecutive reactions or renotes within five minutes of the first, newest entry.
    static func listRows(
        from notifications: [RemoteNotification],
        cachedRenoteTarget: (String) -> String? = { _ in nil },
    ) -> [ListRow] {
        struct GroupKey: Equatable {
            let kind: Kind
            let noteId: String
        }
        func groupKey(for notification: RemoteNotification) -> GroupKey? {
            guard let noteId = notification.targetNoteId else { return nil }
            switch notification.type {
            case .reaction:
                return GroupKey(kind: .reaction, noteId: noteId)
            case .renote:
                // Different renote wrappers can refer to the same original note. If that original
                // is unknown (e.g. in an old cache), do not guess based on rendered text or actor.
                guard let original = notification.renotedNoteId ?? cachedRenoteTarget(noteId), !original.isEmpty else { return nil }
                return GroupKey(kind: .renote, noteId: original)
            default:
                return nil
            }
        }

        var rows: [ListRow] = []
        var previousKey: GroupKey?
        var previousDate: Date?
        for notification in notifications {
            let key = groupKey(for: notification)
            if let key, key == previousKey,
               let previousDate, notification.createdAt <= previousDate,
               let newest = rows.last?.leading.createdAt, newest.timeIntervalSince(notification.createdAt) <= 5 * 60
            {
                rows[rows.count - 1].append(notification)
            } else {
                rows.append(ListRow(leading: notification))
            }
            previousKey = key
            previousDate = notification.createdAt
        }
        return rows
    }
}
