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
