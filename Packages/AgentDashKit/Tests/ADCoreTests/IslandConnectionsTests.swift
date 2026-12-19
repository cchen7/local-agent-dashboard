import ADCore
import Foundation
import Testing

@Test func promptArrivingBeforeStartPicksUpHintsWithoutRewindingOrResurrecting() {
    let now = Date(timeIntervalSince1970: 10_000), earlier = now.addingTimeInterval(-1)
    let id = SessionKey(agent: .copilot, nativeID: "synthetic")
    let hints = IslandTerminalRecord(bundleID: "com.apple.Terminal", directory: nil, tty: nil)
    var state = IslandConnections()
    state.apply([.init(id, at: now, kind: .prompt), .init(id, at: earlier, kind: .start, terminal: hints)], now: now)
    #expect(state.active[id]?.terminal == hints)
    #expect(state.active[id]?.at == now)
    state.apply([.init(id, at: now, kind: .end), .init(id, at: earlier, kind: .start, terminal: hints),
                 .init(id, at: now, kind: .prompt)], now: now)
    #expect(state.active.isEmpty)
}

@Test func independentAgentsWithSameIDAndStaleOrFutureFiles() {
    let now = Date(timeIntervalSince1970: 100_000)
    let a = SessionKey(agent: .claudeCode, nativeID: "same"), b = SessionKey(agent: .copilot, nativeID: "same")
    var state = IslandConnections()
    state.apply([.init(a, at: now, kind: .start), .init(b, at: now, kind: .prompt),
                 .init(a, at: now.addingTimeInterval(3_600), kind: .end)], now: now)
    #expect(state.active.count == 2)
    state.apply([.init(a, at: now, kind: .end)], now: now)
    #expect(state.active[a] == nil && state.active[b] != nil)
    state.apply([], now: now.addingTimeInterval(86_401))
    #expect(state.active.isEmpty)
}

@Test func freshStartWithoutEvidenceClearsTerminalAndDirectoryEvenIfItArrivesLate() {
    let origin = Date(timeIntervalSince1970: 100_000), now = origin.addingTimeInterval(3)
    let id = SessionKey(agent: .claudeCode, nativeID: "resumed")
    let old = IslandTerminalRecord(bundleID: "com.apple.Terminal", directory: "/example/old", tty: "/dev/ttys001")
    let first = IslandConnectionEvent(id, at: origin, kind: .start, terminal: old)
    let resumed = IslandConnectionEvent(id, at: origin.addingTimeInterval(2), kind: .start)
    let prompt = IslandConnectionEvent(id, at: now, kind: .prompt, terminal: old)

    for delivery in [[first, resumed, prompt], [first, prompt, resumed], [prompt, resumed, first]] {
        var state = IslandConnections()
        for event in delivery { state.apply([event], now: now) }
        #expect(state.active[id]?.at == now)
        #expect(state.active[id]?.prompted == true)
        #expect(state.active[id]?.terminal == nil)
    }
}

@Test func delayedEndRevokesInheritedHintWithoutDiscardingTheNewerPrompt() {
    let origin = Date(timeIntervalSince1970: 100_000), now = origin.addingTimeInterval(4)
    let id = SessionKey(agent: .claudeCode, nativeID: "resumed")
    let old = IslandTerminalRecord(bundleID: "com.apple.Terminal", directory: "/example/old", tty: "/dev/ttys001")
    let new = IslandTerminalRecord(bundleID: "com.googlecode.iterm2", directory: "/example/new", tty: "/dev/ttys002")
    let first = IslandConnectionEvent(id, at: origin, kind: .start, terminal: old)
    let end = IslandConnectionEvent(id, at: origin.addingTimeInterval(1), kind: .end)
    let restart = IslandConnectionEvent(id, at: origin.addingTimeInterval(2), kind: .start, terminal: new)
    let prompt = IslandConnectionEvent(id, at: now, kind: .prompt, terminal: old)
    var state = IslandConnections()
    state.apply([first, prompt], now: now)
    #expect(state.active[id]?.terminal == old)
    state.apply([end, first, prompt], now: now)
    #expect(state.active[id]?.at == now && state.active[id]?.prompted == true)
    #expect(state.active[id]?.terminal == nil)
    state.apply([restart, end, prompt], now: now)
    #expect(state.active[id]?.terminal == new)
    #expect(state.active[id]?.at == now && state.active[id]?.prompted == true)
}

@Test func freshPromptsCannotExtendTheLifetimeOfAStartHint() {
    let origin = Date(timeIntervalSince1970: 100_000), justBefore = origin.addingTimeInterval(86_399)
    let now = origin.addingTimeInterval(86_401)
    let id = SessionKey(agent: .copilot, nativeID: "long-running")
    let old = IslandTerminalRecord(bundleID: "com.apple.Terminal", directory: "/example/old", tty: "/dev/ttys001")
    var state = IslandConnections()
    state.apply([.init(id, at: origin, kind: .start, terminal: old),
                 .init(id, at: justBefore, kind: .prompt)], now: justBefore)
    #expect(state.active[id]?.terminal == old)
    #expect(state.terminal(for:id,now:now) == nil) // A click can precede the refresh.
    state.apply([], now: now)
    #expect(state.active[id]?.at == justBefore && state.active[id]?.terminal == nil)
    state.apply([.init(id, at: now, kind: .prompt, terminal: old)], now: now)
    #expect(state.active[id]?.at == now && state.active[id]?.terminal == nil)
}

@Test("ISL-55: the waiting request must match the CLI generation from its own session start")
func waitingJumpRejectsLegacyMismatchedAndReusedSessionIDs() {
    let now = Date(timeIntervalSince1970:100_000), issued = now.addingTimeInterval(-1)
    let id = SessionKey(agent:.claudeCode,nativeID:"reused")
    let tty = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:"/example/fixture",tty:nil,
                                   process:.init(pid:76,startedAtMicros:77))
    let source = IslandProcessIdentity(pid:91,startedAtMicros:101)
    let replacement = IslandProcessIdentity(pid:91,startedAtMicros:102)
    let start = issued.addingTimeInterval(-1)
    var state = IslandConnections()
    state.apply([.init(id,at:start,kind:.start,terminal:tty)],now:now)
    #expect(state.waitingTerminal(for:id,source:source,issued:issued,now:now) == nil)

    let anchored = IslandConnectionEvent(id,at:start.addingTimeInterval(0.1),kind:.start,terminal:tty,sourceProcess:source)
    state.apply([anchored],now:now)
    #expect(state.waitingTerminal(for:id,source:source,issued:issued,now:now) == tty)
    #expect(state.waitingTerminal(for:id,source:replacement,issued:issued,now:now) == nil)
    #expect(state.waitingTerminal(for:id,source:source,issued:anchored.at,now:now) == nil)

    // The old reply is still pending when another copy resumes the ID.
    state.apply([.init(id,at:now,kind:.start,terminal:tty,sourceProcess:replacement)],now:now)
    #expect(state.waitingTerminal(for:id,source:source,issued:issued,now:now) == nil)
    #expect(state.waitingTerminal(for:id,source:replacement,issued:issued,now:now) == nil)
}

@Test("ISL-55: ambiguous or ended starts cannot authorize a waiting shortcut")
func waitingJumpRequiresAnUnambiguousActiveStart() {
    let issued = Date(timeIntervalSince1970:110_000), start = issued.addingTimeInterval(-1)
    let now = issued.addingTimeInterval(2)
    let id = SessionKey(agent:.claudeCode,nativeID:"fixture")
    let tty = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:nil,tty:nil)
    let source = IslandProcessIdentity(pid:91,startedAtMicros:101)
    let event = IslandConnectionEvent(id,at:start,kind:.start,terminal:tty,sourceProcess:source)
    var state = IslandConnections()
    state.apply([event,.init(id,at:now,kind:.prompt)],now:now)
    #expect(state.waitingTerminal(for:id,source:source,issued:issued,now:now) == tty)
    state.apply([.init(id,at:now,kind:.end)],now:now)
    #expect(state.waitingTerminal(for:id,source:source,issued:issued,now:now) == nil)
    state = IslandConnections()
    let duplicate = IslandConnectionEvent(id,at:start,kind:.start,terminal:tty,sourceProcess:source)
    state.apply([event,duplicate],now:now)
    #expect(state.waitingTerminal(for:id,source:source,issued:issued,now:now) == nil)
}

@Test("EXP-I1: Copilot's lazy start keeps the first prompt as the latest activity")
func copilotLazyStartKeepsPrompt() {
    let now = Date(timeIntervalSince1970: 200_000)
    let hints = IslandTerminalRecord(bundleID: "com.apple.Terminal", directory: "/example/work", tty: "/dev/ttys004")
    for agent in [AgentKind.copilot, .claudeCode] {
        let id = SessionKey(agent: agent, nativeID: "lazy")
        let prompt = IslandConnectionEvent(id, at: now, kind: .prompt)
        let start = IslandConnectionEvent(id, at: now.addingTimeInterval(0.02), kind: .start, terminal: hints)
        for delivery in [[prompt, start], [start, prompt]] {
            var state = IslandConnections()
            state.apply(delivery, now: now.addingTimeInterval(1))
            let session = state.active[id]
            #expect(session?.terminal == hints)
            // Claude reports SessionStart at launch, so a later start is a new lifecycle.
            #expect(session?.prompted == (agent == .copilot))
            #expect(session?.latest == (agent == .copilot ? .prompt : .start))
        }
    }
    // Outside the window, or after the turn ended, a start is a new lifecycle.
    let id = SessionKey(agent: .copilot, nativeID: "late")
    var state = IslandConnections()
    state.apply([.init(id, at: now, kind: .prompt), .init(id, at: now.addingTimeInterval(6), kind: .start)],
                now: now.addingTimeInterval(7))
    #expect(state.active[id]?.prompted == false)
    state.apply([.init(id, at: now.addingTimeInterval(8), kind: .stop)], now: now.addingTimeInterval(9))
    #expect(state.active[id]?.latest == .stop && state.active[id]?.prompted == false)
    // A turn that ended before the start is not that start's prompt, in any arrival order.
    let ended = SessionKey(agent: .copilot, nativeID: "ended")
    let p = IslandConnectionEvent(ended, at: now, kind: .prompt)
    let e = IslandConnectionEvent(ended, at: now.addingTimeInterval(1), kind: .end)
    let s = IslandConnectionEvent(ended, at: now.addingTimeInterval(2), kind: .start)
    for delivery in [[p, e, s], [p, s, e], [e, p, s], [e, s, p], [s, p, e], [s, e, p]] {
        var order = IslandConnections()
        order.apply(delivery, now: now.addingTimeInterval(3))
        #expect(order.active[ended]?.latest == .start && order.active[ended]?.prompted == false)
    }
}

@Test("ISL-60: a permission notice stays inside the turn")
func attentionKeepsTheTurnInProgress() {
    let now = Date(timeIntervalSince1970: 210_000), id = SessionKey(agent: .claudeCode, nativeID: "notice")
    var state = IslandConnections()
    state.apply([.init(id, at: now, kind: .start), .init(id, at: now.addingTimeInterval(1), kind: .prompt),
                 .init(id, at: now.addingTimeInterval(2), kind: .attention)], now: now.addingTimeInterval(3))
    #expect(state.active[id]?.latest == .attention && state.active[id]?.prompted == true)
    state.apply([.init(id, at: now.addingTimeInterval(4), kind: .stop)], now: now.addingTimeInterval(5))
    #expect(state.active[id]?.prompted == false)
}

@Test("ISL-60: an unanswered permission notice stays fresh for its lifetime and schedules its own refresh")
func attentionFreshnessAndExpiry() {
    let t = Date(timeIntervalSince1970: 300_000), id = SessionKey(agent: .copilot, nativeID: "notice")
    var state = IslandConnections()
    state.apply([.init(id, at: t, kind: .prompt), .init(id, at: t.addingTimeInterval(1), kind: .attention)],
                now: t.addingTimeInterval(2))
    #expect(state.active[id]?.attentionFresh == true && state.active[id]?.latest == .attention)
    #expect(state.nextExpiry == t.addingTimeInterval(1 + IslandConnections.attentionLifetime))
    state.apply([], now: t.addingTimeInterval(1 + IslandConnections.attentionLifetime + 0.001))
    #expect(state.active[id]?.attentionFresh == false && state.active[id]?.latest == .attention)
    #expect(state.nextExpiry == t.addingTimeInterval(1 + 86_400))
    state.apply([.init(id, at: t.addingTimeInterval(700), kind: .stop)], now: t.addingTimeInterval(700))
    #expect(state.active[id]?.attentionFresh == false && state.active[id]?.latest == .stop)
}

@Test("ISL-4: a Codex connection without a session end stops being active after its idle lifetime")
func codexConnectionIdlesOut() {
    let t = Date(timeIntervalSince1970: 400_000)
    let codex = SessionKey(agent: .codex, nativeID: "codex"), claude = SessionKey(agent: .claudeCode, nativeID: "claude")
    var state = IslandConnections()
    state.apply([.init(codex, at: t, kind: .start), .init(codex, at: t.addingTimeInterval(1), kind: .stop),
                 .init(claude, at: t, kind: .start)], now: t.addingTimeInterval(2))
    #expect(state.active[codex] != nil && state.nextExpiry == t.addingTimeInterval(1 + IslandConnections.idleLifetime))
    state.apply([], now: t.addingTimeInterval(1 + IslandConnections.idleLifetime + 0.001))
    #expect(state.active[codex] == nil && state.active[claude] != nil)
    // A new prompt makes it active again.
    state.apply([.init(codex, at: t.addingTimeInterval(4_000), kind: .prompt)], now: t.addingTimeInterval(4_000))
    #expect(state.active[codex]?.prompted == true)
}

@Test("NFR-7: connection state compares by what it holds, not by when it was last applied")
func connectionStateEqualityIgnoresTheApplyClock() {
    let t = Date(timeIntervalSince1970: 500_000)
    let live = SessionKey(agent: .claudeCode, nativeID: "live"), ended = SessionKey(agent: .claudeCode, nativeID: "ended")
    var state = IslandConnections()
    state.apply([.init(live, at: t, kind: .start), .init(live, at: t.addingTimeInterval(1), kind: .attention)],
                now: t.addingTimeInterval(2))
    // Applying nothing later, with nothing expiring, leaves an equal value.
    var later = state
    later.apply([], now: t.addingTimeInterval(60))
    #expect(later == state)
    // An ended session isn't active, but its end is part of the state.
    var withEnd = state
    withEnd.apply([.init(ended, at: t, kind: .start), .init(ended, at: t.addingTimeInterval(1), kind: .end)],
                  now: t.addingTimeInterval(2))
    #expect(withEnd.active == state.active && withEnd != state)
    // A notice going stale changes no event, but it changes the state.
    var stale = state
    stale.apply([], now: t.addingTimeInterval(2 + IslandConnections.attentionLifetime))
    #expect(stale != state)
}
