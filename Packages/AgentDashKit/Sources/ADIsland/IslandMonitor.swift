import ADCore
import ADStore
import ADPrivacy
import Foundation

public enum IslandMode: Equatable, Sendable { case idle, working, done, failed }

public struct IslandBannerJump: Equatable, Sendable {
    public let id: UUID
    public let session: SessionKey
    public let scope: IslandConnectionScope
    public let terminal: IslandTerminalRecord

    fileprivate init(session: SessionKey, scope: IslandConnectionScope, terminal: IslandTerminalRecord) {
        id = UUID(); self.session = session; self.scope = scope; self.terminal = terminal
    }
}

public struct IslandCard: Identifiable, Equatable, Sendable {
    public let id: SessionKey
    public let status: SessionStatus
    public let title, project, prompt, tool, reply: String?
    public let started, activity, promptTime: Int64?
    public let promptReference: IslandPromptReference?
    public let indexed: Bool
    public let terminal: IslandTerminalRecord?
    /// The indexed turn ended and the session waits for the user's reply.
    public let turnEnded: Bool
    /// The CLI showed its own permission prompt after the latest indexed
    /// activity (a Connected notice). Choosing No or Escape sends no later
    /// callback (EXP-I1), so newer indexed activity clears it; without an
    /// indexed transcript the notice expires instead.
    public let needsYou: Bool
    /// A turn is in progress: running, or waiting inside a turn (a silent tool
    /// call or a permission prompt). Not a reply wait or an idle connection.
    public var inProgress: Bool { needsYou || status == .running || (status == .waiting && !turnEnded) }

    /// Agents append bookkeeping records right after a callback (Claude Code's
    /// stop summary, Copilot CLI's hook end), and Codex CLI writes its turn-end
    /// record after `Stop` (EXP-I1), 5–13 ms later. A notice or turn end
    /// therefore covers indexed activity up to this many milliseconds after
    /// it; shorter than a person answering a prompt.
    public static let hookSlack: Int64 = 500

    public init(_ row: IndexedIslandSession, connected: ConnectedIslandSession? = nil, indexed: Bool = true) {
        func preview(_ text: String?, limit: Int) -> String? {
            guard let text, !text.isEmpty else { return nil }
            // Mask the complete value before clipping or splitting at a newline.
            return String(SecretMasker.mask(text).split(whereSeparator: \.isNewline).first?.prefix(limit) ?? "")
        }
        id = row.id; terminal = connected?.terminal; self.indexed = indexed
        let eventAt = connected.map { Int64($0.at.timeIntervalSince1970 * 1000) }
        let promptedLater = connected?.latest == .prompt && (eventAt ?? 0) > (row.activity ?? 0)
        let covers = eventAt.map { $0 + Self.hookSlack >= (row.activity ?? 0) } ?? false
        let rowLive = row.status == .running || (row.status == .waiting && !row.turnEnded)
        // A notice stays only while the turn is still live in the index, or
        // fresh: a CLI that died at its prompt leaves no answer to clear it.
        needsYou = connected?.latest == .attention && covers
            && (connected?.attentionFresh == true || (indexed && rowLive))
        // The CLI's own turn end needs no silence window (EXP-I1). Activity
        // indexed after it, such as a queued prompt, still wins.
        let stopped = covers && rowLive && connected?.latest == .stop, failed = covers && rowLive && connected?.latest == .fail
        status = needsYou ? .waiting : promptedLater ? .running : stopped ? .waiting : failed ? .failed : row.status
        turnEnded = stopped || (!promptedLater && !needsYou && row.turnEnded)
        title = preview(row.title, limit: 120); project = preview(row.project, limit: 160)
        prompt = preview(row.prompt, limit: 220)
        // Shell assignments can be recognized at the beginning of the target.
        // Mask each raw field before adding presentation labels or clipping.
        if let name = preview(row.tool, limit: 48) {
            tool = preview(row.toolTarget, limit: 160).map { name + " · " + $0 } ?? name
        } else {
            tool = nil
        }
        reply = preview(row.lastReply, limit: 300)
        started = row.started; activity = eventAt.map { max($0,row.activity ?? $0) } ?? row.activity
        promptTime = row.promptTime; promptReference = row.promptReference
    }
}

public struct IslandMonitor: Sendable {
    /// Exact equality: exclusion rules and masking compare characters, not
    /// canonically equivalent spellings, as `String`'s `==` does.
    private static func sameBytes(_ a: String?, _ b: String?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): a.utf8.elementsEqual(b.utf8)
        default: false
        }
    }
    public private(set) var live: [IslandCard] = []
    public private(set) var banner: IslandCard?
    public private(set) var bannerJump: IslandBannerJump?
    private struct Seen: Sendable {
        var status: SessionStatus
        var confirmed: Bool
        var finished: Bool
        var prompt: IslandPromptReference?
        var wasLive: Bool { status == .running || status == .waiting }
    }
    private var previous: [SessionKey: Seen] = [:]
    private var rows: [IndexedIslandSession] = []
    private var connections = IslandConnections()
    private var enabledAgents: Set<AgentKind> = []
    private var eligible: Set<SessionKey> = []
    private var scopes: [SessionKey:IslandConnectionScope] = [:]
    private var excluded: [String] = []
    private var home: String?
    /// Built from `excluded` and `home` when either changes; nil when nothing
    /// is excluded or the rules are invalid (then nothing is permitted).
    private var exclusionRule: PathExclusions?
    /// The last projection's inputs and card for each session. Masking a
    /// card's text is the costly part, so an unchanged card is kept.
    private struct Projected: Sendable {
        let row: IndexedIslandSession, link: ConnectedIslandSession?, indexed: Bool, card: IslandCard
    }
    private var projected: [SessionKey: Projected] = [:]
    /// The prompt whose Done was already shown from a Connected turn end, and
    /// that turn end. The index confirms the same turn later and must not
    /// announce it again.
    private var announced: [SessionKey: (key: String, stop: Int64)] = [:]
    public private(set) var seeded = false

    public init() {}
    /// Sessions with a turn in progress. Sessions waiting for a reply and
    /// idle Connected sessions stay in the Monitor list but do not keep the
    /// collapsed Island working (ISL-4: Idle is hidden).
    public var working: [IslandCard] { live.filter(\.inProgress) }
    /// The CLI shows its own permission prompt; the user answers in the terminal.
    public var needsYou: [IslandCard] { live.filter(\.needsYou) }
    /// Turns in progress that do not wait for the user.
    public var running: [IslandCard] { live.filter { $0.inProgress && !$0.needsYou } }
    public var mode: IslandMode {
        if let banner { return banner.status == .failed ? .failed : .done }
        return live.contains(where:\.inProgress) ? .working : .idle
    }
    /// An initial snapshot and repeated updates never replay a sound or banner.
    @discardableResult public mutating func ingest(_ snapshot: IslandIndexSnapshot) -> Bool {
        let withheld = snapshot.withheldConnections
        eligible = snapshot.eligibleConnections.intersection(scopes.keys).subtracting(withheld)
        return ingest(snapshot.rows.filter { !withheld.contains($0.id) })
    }

    @discardableResult package mutating func ingest(_ rows: [IndexedIslandSession]) -> Bool {
        self.rows = rows
        project()
        defer {
            var next: [SessionKey:Seen] = [:]
            for row in rows {
                if row.statusConfirmed {
                    next[row.id] = Seen(status:row.status,confirmed:true,finished:Self.finished(row) || announcedTurn(row),
                                        prompt:row.promptReference)
                } else if let prior = previous[row.id] {
                    // The index has new records but still has the old inferred status.
                    next[row.id] = prior
                } else if row.status == .running || row.status == .waiting {
                    next[row.id] = Seen(status:row.status,confirmed:false,finished:false,prompt:row.promptReference)
                }
            }
            previous = next; seeded = true
            announced = announced.filter { next[$0.key] != nil }
        }
        guard seeded else { return false }
        retractContinuedTurns()
        if let banner, !rows.contains(where: {
            $0.id == banner.id && ($0.status != .running || announcedTurn($0))
                && $0.promptReference?.key == banner.promptReference?.key
                && !connectedPromptFollows(banner.id,activity:banner.activity)
        }) { dismissBanner() }
        revokeBannerJumpIfNeeded()
        let finished = rows.filter { row in
            guard row.statusConfirmed, Self.finished(row), let prior = previous[row.id],
                  !connectedPromptFollows(row.id, activity:row.activity),
                  row.status == .failed || !announcedTurn(row) else { return false }
            if row.promptReference?.key == prior.prompt?.key {
                // A fresh subscription can see a historical row while its
                // status is being recomputed. Reconfirmation is only a baseline.
                return prior.confirmed && prior.wasLive && (row.status == .failed || !prior.finished)
            }
            // GRDB can coalesce the intermediate running snapshot of a fast turn.
            guard let prompt = row.promptReference else { return false }
            return prior.prompt.map { prompt.follows($0) } ?? true
        }
        guard let chosen = (finished.first { $0.status == .failed } ?? finished.first) else { return announceStop() }
        if banner?.status == .failed, chosen.status != .failed { return false }
        show(chosen)
        return true
    }
    private static func finished(_ row: IndexedIslandSession) -> Bool {
        row.status == .failed || row.status == .completed || row.turnEnded
    }

    private mutating func show(_ chosen: IndexedIslandSession) {
        // A completion is about the confirmed indexed turn. A newer hook
        // prompt can update the live card, but it must not change this readout.
        let shown = IslandCard(chosen)
        banner = shown
        bannerJump = nil
        if chosen.promptReference != nil, let prompt = chosen.promptTime,
           let activity = chosen.activity, prompt <= activity,
           connections.terminalStart(for:chosen.id,precedes:prompt), let scope = scopes[chosen.id],
           let terminal = terminal(forBanner:shown), terminal.bundleID != nil, terminal.process != nil {
            bannerJump = .init(session:chosen.id,scope:scope,terminal:terminal)
        }
    }

    private func announcedTurn(_ row: IndexedIslandSession) -> Bool {
        row.promptReference.map { announced[row.id]?.key == $0.key } ?? false
    }

    /// Another Stop hook can block the end of a turn, which then continues
    /// under the same prompt. New indexed work after the announced stop
    /// withdraws that Done, so the real end can be announced.
    private mutating func retractContinuedTurns() {
        for row in rows {
            // New work, or a new end-of-turn record, after the announced stop.
            // A slow hook's bookkeeping line moves neither signal.
            guard let shown = announced[row.id], row.promptReference?.key == shown.key, row.statusConfirmed,
                  row.status == .running,
                  let latest = row.turnFinished ? row.turnFinishedAt : row.activity,
                  latest > shown.stop + IslandCard.hookSlack else { continue }
            announced[row.id] = nil
            if banner?.id == row.id && banner?.promptReference?.key == shown.key { dismissBanner() }
        }
    }

    /// The index already holds the CLI's end-of-turn record and waits only for
    /// silence; a Connected turn end that no indexed activity follows confirms
    /// it now (EXP-I1). The turn must have been seen live, as for an indexed Done.
    private func stopConfirms(_ row: IndexedIslandSession) -> Bool {
        guard row.statusConfirmed, row.turnFinished, let reference = row.promptReference,
              let prompt = row.promptTime, let activity = row.activity, prompt <= activity,
              announced[row.id]?.key != reference.key, let prior = previous[row.id],
              // The same rules as an indexed Done, including a coalesced fast turn.
              prior.prompt?.key == reference.key ? prior.confirmed && prior.wasLive && !prior.finished
                : prior.prompt.map({ reference.follows($0) }) ?? true,
              let item = connections.active[row.id], item.latest == .stop, permitted(item),
              // A stop after a newer Connected prompt belongs to a later turn.
              item.lastPrompt.map({ Int64($0.timeIntervalSince1970 * 1000) < prompt + IslandCard.hookSlack }) ?? true
        else { return false }
        return Int64(item.at.timeIntervalSince1970 * 1000) + IslandCard.hookSlack >= activity
    }

    private mutating func announceStop() -> Bool {
        guard seeded, banner?.status != .failed else { return false }
        guard let row = rows.first(where: { stopConfirms($0) }), let key = row.promptReference?.key,
              let stop = connections.active[row.id].map({ Int64($0.at.timeIntervalSince1970 * 1000) })
        else { return false }
        announced[row.id] = (key,stop)
        show(IndexedIslandSession(id:row.id,status:.waiting,title:row.title,project:row.project,prompt:row.prompt,
                                  tool:nil,lastReply:row.lastReply,started:row.started,activity:row.activity,
                                  promptTime:row.promptTime,turnEnded:true,promptReference:row.promptReference))
        return true
    }
    public mutating func dismissBanner() { banner = nil; bannerJump = nil }

    /// Returns true when a Connected turn end announces a new Done banner.
    @discardableResult
    public mutating func useConnections(_ state: IslandConnections, registrations: [AgentKind:UUID],
                                        exclusions: [String], home: String?) -> Bool {
        let next = state.scopes(registrations:registrations)
        // A privacy decision belongs to an observed connection. Losing it or
        // changing its start/installation requires a fresh index snapshot.
        eligible = eligible.filter { next[$0] != nil && next[$0] == scopes[$0] }
        scopes = next
        connections = state; enabledAgents = Set(registrations.keys)
        if !exclusions.elementsEqual(excluded, by:Self.sameBytes) || !Self.sameBytes(home, self.home) {
            excluded = exclusions; self.home = home
            exclusionRule = exclusions.isEmpty ? nil : try? PathExclusions(exclusions, hostHome:home)
        }
        project()
        if let banner, (scopes[banner.id] != nil && !eligible.contains(banner.id))
            || connectedPromptFollows(banner.id,activity:banner.activity) { dismissBanner() }
        revokeBannerJumpIfNeeded()
        if seeded { retractContinuedTurns() }
        return announceStop()
    }

    private func terminal(forBanner card: IslandCard) -> IslandTerminalRecord? {
        guard let projected = live.first(where:{ $0.id == card.id && $0.indexed && $0.status != .running })
        else { return nil }
        if card.status == .failed { return projected.status == .failed ? projected.terminal : nil }
        // A confirmed waiting-for-reply row can later normalize to completed.
        // Both belong to this same Done banner; a later prompt or failure does not.
        guard rows.contains(where:{
            $0.id == card.id && $0.promptReference?.key == card.promptReference?.key &&
                $0.statusConfirmed && $0.status != .failed && (Self.finished($0) || announcedTurn($0))
        }) else { return nil }
        return projected.terminal
    }

    private mutating func revokeBannerJumpIfNeeded() {
        guard let jump = bannerJump else { return }
        guard let banner, banner.id == jump.session, scopes[jump.session] == jump.scope,
              terminal(forBanner:banner) == jump.terminal else { bannerJump = nil; return }
    }
    private func permitted(_ item: ConnectedIslandSession) -> Bool {
        guard enabledAgents.contains(item.id.agent), eligible.contains(item.id) else { return false }
        if excluded.isEmpty { return true }
        guard let path = item.terminal?.directory, let exclusionRule else { return false }
        return exclusionRule.decision(for:path) == .notExcluded
    }
    private func connectedPromptFollows(_ id: SessionKey, activity: Int64?) -> Bool {
        guard let item = connections.active[id], item.prompted, permitted(item) else { return false }
        return Int64(item.at.timeIntervalSince1970 * 1000) > (activity ?? 0)
    }
    private func card(_ row: IndexedIslandSession, connected link: ConnectedIslandSession?, indexed: Bool) -> IslandCard {
        if let last = projected[row.id], last.indexed == indexed, last.row == row, last.link == link,
           Self.identicalText(last.row, last.link, row, link) { return last.card }
        return IslandCard(row, connected:link, indexed:indexed)
    }
    /// `==` treats canonically equivalent spellings as equal, and a session key
    /// can match another session's that way. Masking and display use the exact
    /// characters, so a kept card needs the same bytes in every text it uses.
    private static func identicalText(_ a: IndexedIslandSession, _ x: ConnectedIslandSession?,
                                      _ b: IndexedIslandSession, _ y: ConnectedIslandSession?) -> Bool {
        sameBytes(a.id.nativeID,b.id.nativeID) && sameBytes(a.title,b.title) && sameBytes(a.project,b.project)
            && sameBytes(a.prompt,b.prompt) && sameBytes(a.tool,b.tool) && sameBytes(a.toolTarget,b.toolTarget)
            && sameBytes(a.lastReply,b.lastReply) && sameBytes(a.promptReference?.key,b.promptReference?.key)
            && sameBytes(x?.terminal?.bundleID,y?.terminal?.bundleID)
            && sameBytes(x?.terminal?.directory,y?.terminal?.directory) && sameBytes(x?.terminal?.tty,y?.terminal?.tty)
    }
    private mutating func project() {
        let indexed = Set(rows.map(\.id))
        var result: [IslandCard] = [], kept: [SessionKey: Projected] = [:]
        func add(_ row: IndexedIslandSession, connected link: ConnectedIslandSession?, indexed: Bool) {
            let made = card(row, connected:link, indexed:indexed)
            kept[row.id] = .init(row:row, link:link, indexed:indexed, card:made)
            result.append(made)
        }
        for row in rows {
            if scopes[row.id] != nil && !eligible.contains(row.id) { continue }
            let link = connections.active[row.id].flatMap { permitted($0) ? $0 : nil }
            if let end = connections.endedAt(row.id), enabledAgents.contains(row.id.agent),
               Int64(end.timeIntervalSince1970 * 1000) >= (row.activity ?? 0) { continue }
            if row.status == .running || row.status == .waiting || link != nil {
                add(row, connected:link, indexed:true)
            }
        }
        for item in connections.active.values where !indexed.contains(item.id) && permitted(item) {
            let row = IndexedIslandSession(id:item.id,status:.unknown,title:nil,project:item.terminal?.directory,
                                           prompt:nil,tool:nil,lastReply:nil,started:nil,activity:nil)
            add(row, connected:item, indexed:false)
        }
        projected = kept
        live = result.sorted { a,b in
            if a.needsYou != b.needsYou { return a.needsYou }
            if (a.status == .running) != (b.status == .running) { return a.status == .running }
            if a.activity != b.activity { return (a.activity ?? 0) > (b.activity ?? 0) }
            return (a.id.agent.rawValue,a.id.nativeID) < (b.id.agent.rawValue,b.id.nativeID)
        }
    }
}

public struct IslandFit: Equatable, Sendable {
    public let frame: CGRect

    public static func heightLimit(display: CGRect, visible: CGRect) -> CGFloat {
        max(1, min(display.height * 0.8, display.maxY - visible.minY - 12))
    }

    public init(display: CGRect, visible: CGRect, center: CGFloat, desired: CGSize) {
        let left = max(display.minX, visible.minX), right = min(display.maxX, visible.maxX)
        let width = max(1, min(desired.width, display.width - 32, right - left))
        let height = max(1, min(desired.height, Self.heightLimit(display:display,visible:visible)))
        let x = min(max(left, center - width / 2), right - width)
        frame = CGRect(x: x, y: display.maxY - height, width: width, height: height)
    }
}

public enum IslandMonitorLayout {
    public static let filters: CGFloat = 34
    public static let footer: CGFloat = 38
    public static let rowSpacing: CGFloat = 5

    public static func rowHeight(compact: Bool) -> CGFloat { compact ? 44 : 70 }

    public static func prefersCompact(displayHeight: CGFloat, heightBelowEars: CGFloat) -> Bool {
        displayHeight < 760 || heightBelowEars < height(cardCount:3,compact:false)
    }

    public static func showsSessionRows(cardCount: Int, heightBelowEars: CGFloat, compact: Bool) -> Bool {
        cardCount > 0 && heightBelowEars >= height(cardCount:min(2,cardCount),compact:compact)
    }

    /// Height below the ears, including a complete first row and fixed controls.
    public static func height(cardCount: Int, compact: Bool) -> CGFloat {
        let rows = CGFloat(min(5, max(1, cardCount)))
        return filters + footer + rows * rowHeight(compact:compact) + (rows - 1) * rowSpacing
    }
}
