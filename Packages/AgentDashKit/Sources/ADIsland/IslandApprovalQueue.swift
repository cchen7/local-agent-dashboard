import ADCore
import ADPrivacy
import Foundation

/// Read-only order and summaries for a snapshot of normalized requests.
/// A producer must first establish that each request is authorized and live.
public struct IslandApprovalQueue: Sendable {
    public struct Summary: Identifiable, Sendable {
        public let id: UUID
        public let agent: AgentKind
        public let project: String?
        public let tool: String?
    }

    public struct Request: Sendable {
        public let summary: Summary
        public let received: Date
        public let details: IslandApprovalDetails

        public init(id: UUID, agent: AgentKind, project: String?, tool: String, received: Date,
                    details: IslandApprovalDetails) {
            summary = .init(id:id,agent:agent,project:project.flatMap(Self.label),tool:Self.label(tool))
            self.received = received
            self.details = details
        }

        private static func label(_ raw: String) -> String? {
            guard raw.utf8.count <= 4096 else { return nil }
            let masked = IndexSecretMasker.approvalText(raw)
            let singleLine = masked.split(whereSeparator:\.isWhitespace).joined(separator:" ")
            guard !singleLine.isEmpty else { return nil }
            return singleLine.count > 120 ? String(singleLine.prefix(119)) + "…" : singleLine
        }
    }

    public let oldest: Request
    public let waitingCount: Int
    /// Full count stays available when only a subset of summaries fits.
    public let waiting: [Summary]

    public init?(_ requests: [Request]) {
        var seen = Set<UUID>()
        guard !requests.isEmpty, requests.allSatisfy({
            $0.received.timeIntervalSinceReferenceDate.isFinite && seen.insert($0.summary.id).inserted
        }) else { return nil }
        let ordered = requests.sorted {
            if $0.received != $1.received { return $0.received < $1.received }
            return $0.summary.id.uuidString < $1.summary.id.uuidString
        }
        oldest = ordered[0]
        waitingCount = ordered.count-1
        waiting = ordered.dropFirst().prefix(9).map(\.summary)
    }
}

/// One sound opportunity per live request, even if it leaves and re-enters the head.
public struct IslandApprovalSoundHistory {
    private static let capacity = 256
    private var presented: [UUID:Date] = [:]
    private var suppressedUntil = Date.distantPast

    public init() {}

    /// Call on the first display attempt, even if the sound is muted or no
    /// display is available. The next refresh is not a new arrival.
    public mutating func recordPresentation(_ id: UUID, expires: Date, now: Date = .now) -> Bool {
        presented = presented.filter { $0.value > now }
        guard expires > now, presented[id] == nil else { return false }
        // If a presentation could not be recorded, silence unknown IDs until
        // all skipped requests expire. A recovered slot alone cannot prove
        // that an untracked request is being presented for the first time.
        guard suppressedUntil <= now, presented.count < Self.capacity else {
            suppressedUntil = max(suppressedUntil,expires)
            return false
        }
        presented[id] = expires
        return true
    }
}
