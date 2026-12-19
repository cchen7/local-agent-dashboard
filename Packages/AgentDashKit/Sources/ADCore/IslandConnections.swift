import Foundation

/// Facts learned from a validated local non-blocking hook; never a permission request.
public struct IslandConnectionEvent: Equatable, Sendable {
    /// The raw value orders events stamped in the same millisecond.
    /// `attention` means the CLI shows its own permission prompt; `stop` and
    /// `fail` end a turn. Only `start` and `end` are lifecycle boundaries.
    public enum Kind: Int, Sendable { case start, prompt, attention, stop, fail, end }
    public let session: SessionKey
    public let at: Date
    public let kind: Kind
    public let terminal: IslandTerminalRecord?
    public let recordID: UUID
    public let sourceProcess: IslandProcessIdentity?
    public init(_ session: SessionKey, at: Date, kind: Kind, terminal: IslandTerminalRecord? = nil, recordID: UUID = UUID(),
                sourceProcess: IslandProcessIdentity? = nil) {
        self.session = session; self.at = at; self.kind = kind; self.terminal = terminal
        self.recordID = recordID; self.sourceProcess = sourceProcess
    }

    fileprivate func follows(_ previous: Self) -> Bool {
        if at != previous.at { return at > previous.at }
        if kind != previous.kind { return kind.rawValue > previous.kind.rawValue }
        return recordID.uuidString > previous.recordID.uuidString
    }

    /// Copilot CLI 1.0.89 reports `sessionStart` lazily, about 20 ms after
    /// the first prompt of a new or resumed session (EXP-I1). That start
    /// is a boundary, but it must not hide the turn its prompt began.
    static let lazyStartWindow: TimeInterval = 5
}

public struct IslandTerminalRecord: Equatable, Sendable {
    public let bundleID, directory, tty: String?
    public let process: IslandProcessIdentity?
    public let iTermSessionGUID: UUID?
    public let ptyGeneration: IslandPTYGeneration?
    public init(bundleID: String?, directory: String?, tty: String?, process: IslandProcessIdentity? = nil,
                iTermSessionGUID: UUID? = nil, ptyGeneration: IslandPTYGeneration? = nil) {
        self.bundleID = bundleID; self.directory = directory; self.tty = tty
        self.process = process
        self.iTermSessionGUID = iTermSessionGUID; self.ptyGeneration = ptyGeneration
    }
}

public struct ConnectedIslandSession: Identifiable, Equatable, Sendable {
    public let id: SessionKey
    public var at: Date
    public var terminal: IslandTerminalRecord?
    /// A turn is in progress: the latest event is a prompt or a permission notice.
    public var prompted: Bool
    /// The newest prompt, which names the turn a later notice or stop belongs to.
    public var lastPrompt: Date?
    /// The kind of the latest event (never `end` for an active session). A
    /// Copilot start right after its prompt reports that prompt instead.
    public var latest: IslandConnectionEvent.Kind
    /// The latest activity is a permission notice from the last
    /// `attentionLifetime`. Without an indexed transcript nothing else can
    /// clear a notice answered with No or Escape (EXP-I1).
    public var attentionFresh: Bool
    fileprivate let boundaryID: UUID?
    fileprivate let ambiguousStart: Bool
}

public struct IslandConnectionScope: Equatable, Sendable {
    fileprivate let installation: UUID
    fileprivate let boundaryID: UUID?
    fileprivate let ambiguousStart: Bool
}

public struct IslandConnections: Equatable, Sendable {
    private static let lifetime: TimeInterval = 86_400
    public static let attentionLifetime: TimeInterval = 600
    /// Codex CLI reports no reliable session end (EXP-I1). Its connection
    /// stops being active after this long without a callback, as an indexed
    /// reply wait does; the history and its terminal hints stay.
    public static let idleLifetime: TimeInterval = 1_800
    private static func endsSilently(_ agent: AgentKind) -> Bool { agent == .codex }
    private struct History: Equatable, Sendable {
        /// Newest event of every kind, of non-boundary kinds, and of ends.
        var newest: IslandConnectionEvent
        var activity: IslandConnectionEvent?
        var end: IslandConnectionEvent?
        var prompt: IslandConnectionEvent?
        var boundary: IslandConnectionEvent?
        var ambiguousStart = false

        /// Independent of arrival order: a lazy Copilot start keeps the
        /// prompt it follows only when no end lies between them.
        var latest: IslandConnectionEvent {
            if newest.kind == .start, newest.session.agent == .copilot, let activity, activity.kind == .prompt,
               activity.at <= newest.at, newest.at.timeIntervalSince(activity.at) <= IslandConnectionEvent.lazyStartWindow,
               end.map({ activity.follows($0) }) ?? true { return activity }
            return newest
        }

        func terminal(since cutoff: Date) -> IslandTerminalRecord? {
            guard !ambiguousStart, let boundary, boundary.kind == .start, boundary.at >= cutoff else { return nil }
            return boundary.terminal
        }
    }
    private var histories: [SessionKey: History] = [:]
    private var lastApplied = Date.distantPast
    public private(set) var active: [SessionKey: ConnectedIslandSession] = [:]
    public init() {}

    /// Equal when both hold the same histories and active sessions, which is
    /// everything the App reads. The time of the last `apply` is left out: it
    /// only bounds `nextExpiry`, which the feed reads from its own value. So
    /// applying no events later, with nothing expiring, gives an equal value.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.histories == rhs.histories && lhs.active == rhs.active
    }
    public func endedAt(_ id: SessionKey) -> Date? { histories[id].flatMap { $0.latest.kind == .end ? $0.latest.at : nil } }
    public func terminal(for id: SessionKey, now: Date) -> IslandTerminalRecord? {
        histories[id]?.terminal(since:now.addingTimeInterval(-Self.lifetime))
    }

    /// Resuming the same CLI session ID may create a different process and
    /// terminal. The currently active start must precede this request and
    /// name the same CLI generation that actually issued it.
    public func waitingTerminal(for id: SessionKey, source: IslandProcessIdentity, issued: Date, now: Date) -> IslandTerminalRecord? {
        guard issued <= now, active[id] != nil,
              let history = histories[id], let boundary = history.boundary,
              boundary.sourceProcess == source, boundary.at < issued else { return nil }
        return history.terminal(since:now.addingTimeInterval(-Self.lifetime))
    }

    /// Two independent records stamped in the same millisecond cannot
    /// prove which came first. A failed prompt needs a strictly older start.
    package func terminalStart(for id: SessionKey, precedes promptMilliseconds: Int64) -> Bool {
        guard let history = histories[id], !history.ambiguousStart,
              let start = history.boundary, start.kind == .start else { return false }
        return (start.at.timeIntervalSince1970 * 1000).rounded() < Double(promptMilliseconds)
    }

    public func scopes(registrations: [AgentKind:UUID]) -> [SessionKey:IslandConnectionScope] {
        var result: [SessionKey:IslandConnectionScope] = [:]
        for (key,value) in active {
            guard let installation = registrations[key.agent] else { continue }
            result[key] = .init(installation:installation,boundaryID:value.boundaryID,ambiguousStart:value.ambiguousStart)
        }
        return result
    }

    /// Drive one refresh when state would expire even with no new files.
    public var nextExpiry: Date? {
        let retention = histories.values.lazy.map { history in
            let boundary = history.boundary
            let hintAt = (!history.ambiguousStart && boundary?.kind == .start && boundary?.terminal != nil) ? boundary?.at : nil
            return hintAt ?? history.newest.at
        }.min()?.addingTimeInterval(Self.lifetime)
        let attention = histories.values.lazy.filter { $0.latest.kind == .attention }
            .map { $0.latest.at.addingTimeInterval(Self.attentionLifetime) }.filter { $0 >= lastApplied }.min()
        let idle = histories.values.lazy.filter { Self.endsSilently($0.newest.session.agent) }
            .map { $0.newest.at.addingTimeInterval(Self.idleLifetime) }.filter { $0 >= lastApplied }.min()
        return [retention, attention, idle].compactMap { $0 }.min()
    }
    public mutating func keepAgents(_ agents: Set<AgentKind>) {
        histories = histories.filter { agents.contains($0.key.agent) }
        active = active.filter { agents.contains($0.key.agent) }
    }

    /// Activity and the most recent start/end are independent. A late boundary
    /// can change the terminal without rewinding a newer prompt. A terminal in
    /// a v1 prompt may have been copied before that boundary was seen.
    public mutating func apply(_ events: [IslandConnectionEvent], now: Date) {
        lastApplied = now
        let cutoff = now.addingTimeInterval(-Self.lifetime)
        let latestAllowed = now.addingTimeInterval(5)
        for event in events where event.at >= cutoff && event.at <= latestAllowed {
            let key = event.session
            var history = histories[key] ?? History(newest:event)
            if event.follows(history.newest) { history.newest = event }
            if event.kind == .end, history.end.map({ event.follows($0) }) ?? true { history.end = event }
            if event.kind == .prompt, history.prompt.map({ event.follows($0) }) ?? true { history.prompt = event }
            if event.kind != .start, event.kind != .end, history.activity.map({ event.follows($0) }) ?? true {
                history.activity = event
            }
            if event.kind == .start || event.kind == .end {
                if let boundary = history.boundary,
                   event.kind == .start, boundary.kind == .start, event.at == boundary.at {
                    // The wire timestamp has millisecond precision. Different
                    // IDs do not tell us which of two starts actually came last.
                    if event.recordID != boundary.recordID { history.ambiguousStart = true }
                } else if history.boundary.map({ event.follows($0) }) ?? true {
                    history.boundary = event
                    history.ambiguousStart = false
                }
            }
            histories[key] = history
        }
        for (key, history) in histories {
            let latest = history.latest
            guard history.newest.at >= cutoff else {
                histories.removeValue(forKey:key)
                active.removeValue(forKey:key)
                continue
            }
            if let boundary = history.boundary, boundary.at < cutoff { histories[key]?.boundary = nil }
            guard latest.kind != .end,
                  !Self.endsSilently(key.agent) || now.timeIntervalSince(history.newest.at) <= Self.idleLifetime
            else { active.removeValue(forKey:key); continue }
            let boundary = history.boundary.flatMap { $0.at >= cutoff ? $0 : nil }
            active[key] = .init(id:key, at:latest.at, terminal:history.terminal(since:cutoff),
                                prompted:latest.kind == .prompt || latest.kind == .attention, lastPrompt:history.prompt?.at,
                                latest:latest.kind,
                                attentionFresh:latest.kind == .attention && now.timeIntervalSince(latest.at) <= Self.attentionLifetime,
                                boundaryID:boundary?.recordID,
                                ambiguousStart:boundary != nil && history.ambiguousStart)
        }
    }
}
