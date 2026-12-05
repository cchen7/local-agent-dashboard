import Foundation

/// Decides which new, verified approvals may produce one generic reminder.
/// The caller supplies only requests owned by the active Respond reader.
public struct IslandApprovalReminder {
    public struct Pending: Equatable, Sendable {
        public let id: UUID
        public let expires: Date

        public init(id: UUID, expires: Date) {
            self.id = id
            self.expires = expires
        }
    }

    private var seen: [UUID:Date] = [:]
    private var offered: Pending?

    public init() {}

    /// Keep a single reminder while its request is current. Seeing a request
    /// while visible or disabled still consumes its arrival: hiding the
    /// panel, enabling reminders or advancing the queue must not replay it.
    public mutating func update(_ requests: [Pending], canRemind: Bool, now: Date) -> Pending? {
        seen = seen.filter { $0.value > now }
        let live = requests.filter { $0.expires > now }
        let firstNew = live.first { seen[$0.id] == nil }
        for item in live { seen[item.id] = item.expires }
        if !canRemind { offered = nil }
        else if offered.map({ live.contains($0) }) != true { offered = firstNew }
        return offered
    }
}
