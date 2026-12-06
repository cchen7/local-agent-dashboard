import ADCore
import ADIsland
import ADStore
import Foundation
import Testing

/// Connected permission notices and turn ends (EXP-I1, DEV-156/157) on top of the index.
private struct AttentionFixture {
    let session = SessionKey(agent:.claudeCode,nativeID:"synthetic-attention")
    let registrations = [AgentKind.claudeCode:UUID()]
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:"/example/work",tty:nil,
                                        process:.init(pid:42,startedAtMicros:12_000_000))
    func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970:seconds) }

    func snapshot(_ status: SessionStatus, activity: Int64 = 100_900, turnEnded: Bool = false, turnFinished: Bool = false,
                  finishedAt: Int64? = nil, key: String = "synthetic-prompt", extra: [SessionKey] = []) -> IslandIndexSnapshot {
        .init(rows:[.init(id:session,status:status,title:"Synthetic task",project:nil,prompt:"Synthetic prompt",tool:nil,
                          lastReply:"Synthetic reply",started:nil,activity:activity,promptTime:100_000,turnEnded:turnEnded,
                          promptReference:.init(sequence:1,eventID:5,key:key),turnFinished:turnFinished,
                          turnFinishedAt:finishedAt ?? activity)],
              eligibleConnections:Set([session] + extra))
    }
    func use(_ state: IslandConnections, in monitor: inout IslandMonitor) -> Bool {
        monitor.useConnections(state,registrations:registrations,exclusions:[],home:nil)
    }
    func started() -> IslandConnections {
        var state = IslandConnections()
        state.apply([.init(session,at:at(99.5),kind:.start,terminal:terminal),.init(session,at:at(100),kind:.prompt)],now:at(100.1))
        return state
    }
}

@Test("ISL-60: a Connected turn end shows Done once, without the silence window")
func stopAfterIndexedTurnEndShowsDoneOnce() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    _ = f.use(state,in:&monitor)
    let r1 = monitor.ingest(f.snapshot(.running))
    #expect(!r1)
    // The index has the CLI's end-of-turn record but still waits for silence.
    let r2 = monitor.ingest(f.snapshot(.running,turnFinished:true))
    #expect(!r2)
    #expect(monitor.mode == .working)
    state.apply([.init(f.session,at:f.at(101),kind:.stop)],now:f.at(101.1))
    let r3 = f.use(state,in:&monitor)
    #expect(r3)
    #expect(monitor.mode == .done && monitor.banner?.reply == "Synthetic reply")
    #expect(monitor.working.isEmpty && monitor.live.first?.turnEnded == true)
    // Repeated updates and the index's own confirmation never announce it again.
    let r4 = f.use(state,in:&monitor)
    #expect(!r4)
    let r5 = monitor.ingest(f.snapshot(.running,turnFinished:true))
    #expect(!r5)
    #expect(monitor.banner != nil)
    let r6 = monitor.ingest(f.snapshot(.waiting,turnEnded:true))
    #expect(!r6)
    let r7 = monitor.ingest(f.snapshot(.completed))
    #expect(!r7)
    #expect(monitor.mode == .done)
    // The next prompt starts a new turn and dismisses this Done.
    state.apply([.init(f.session,at:f.at(102),kind:.prompt)],now:f.at(102.1))
    let r8 = f.use(state,in:&monitor)
    #expect(!r8)
    #expect(monitor.banner == nil && monitor.mode == .working)
}

@Test("ISL-60: a turn end that arrives before the index catches up announces when it does")
func stopBeforeIndexedTurnEnd() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running))
    state.apply([.init(f.session,at:f.at(101),kind:.stop)],now:f.at(101.1))
    let r9 = f.use(state,in:&monitor)
    #expect(!r9)
    #expect(monitor.working.isEmpty)
    let r10 = monitor.ingest(f.snapshot(.running,turnFinished:true))
    #expect(r10)
    #expect(monitor.mode == .done)
}

@Test("ISL-60: indexed activity after the turn end, or no end record, keeps the turn running")
func staleOrUnconfirmedStopDoesNotEndTheTurn() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running))
    state.apply([.init(f.session,at:f.at(100.5),kind:.stop)],now:f.at(100.6))
    _ = f.use(state,in:&monitor)
    let r11 = monitor.ingest(f.snapshot(.running,activity:103_000,turnFinished:true))   // work continued after the stop
    #expect(!r11)
    #expect(monitor.mode == .working)
    var fresh = IslandMonitor(), later = f.started()
    _ = f.use(later,in:&fresh)
    _ = fresh.ingest(f.snapshot(.running))
    later.apply([.init(f.session,at:f.at(101),kind:.stop)],now:f.at(101.1))
    let r12 = f.use(later,in:&fresh)
    #expect(!r12)
    let r13 = fresh.ingest(f.snapshot(.running))                       // no end-of-turn record yet
    #expect(!r13)
    #expect(fresh.banner == nil)
}

@Test("ISL-60: a permission notice after the latest indexed activity needs the user")
func permissionNoticeNeedsYouUntilNewerActivity() {
    let f = AttentionFixture()
    let other = SessionKey(agent:.claudeCode,nativeID:"synthetic-unindexed")
    var state = f.started(), monitor = IslandMonitor()
    state.apply([.init(f.session,at:f.at(101),kind:.attention),
                 .init(other,at:f.at(99),kind:.start),.init(other,at:f.at(101),kind:.attention)],now:f.at(101.1))
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running,extra:[other]))
    #expect(Set(monitor.needsYou.map(\.id)) == [f.session,other])
    #expect(monitor.live.prefix(2).allSatisfy { $0.needsYou })
    #expect(monitor.running.isEmpty && monitor.mode == .working)
    // An answer in the terminal (allow, deny or Escape) is indexed after the notice.
    _ = monitor.ingest(f.snapshot(.running,activity:103_500,extra:[other]))
    #expect(monitor.needsYou.map(\.id) == [other])
    #expect(monitor.running.map(\.id) == [f.session])
    // Nothing else can clear an unindexed session's notice; it expires.
    state.apply([],now:f.at(101 + IslandConnections.attentionLifetime + 0.01))
    _ = f.use(state,in:&monitor)
    #expect(monitor.needsYou.isEmpty)
}

@Test("ISL-60: the index exposes a running turn whose end record it already holds, with that turn's reply",
      .timeLimit(.minutes(1)))
func indexedTurnFinishedCarriesTheReply() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("island-finished-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let store = try AgentStore(databaseURL:dir.appendingPathComponent("index.sqlite"))
    let source = try store.upsertSource(.init(agent:.claudeCode,label:"Synthetic",rootURL:dir))
    let id = SessionKey(agent:.claudeCode,nativeID:"turn-finished")
    func confirm(_ action: PersistedRunningActivity.Action) throws {
        let item = try #require(try store.statusWork(at:100_000).first)
        _ = try store.applyStatuses([.init(id:item.id,revision:item.revision,status:.running,reason:"recentActivity",nextAt:nil,
                                           activity:.init(action:action,lastEventAt:3000))])
    }
    try store.write([
        .session(.init(key:id,sourceID:source,environment:"Local",startedAt:1,lastEventAt:3000,status:.running)),
        .event(.init(session:id,sequence:1,timestamp:1000,kind:.assistant,text:"previous reply",dedupeKey:"r0")),
        .event(.init(session:id,sequence:2,timestamp:2000,kind:.user,text:"synthetic prompt",dedupeKey:"p1")),
        .event(.init(session:id,sequence:3,timestamp:2500,kind:.toolResult,metadataJSON:#"{"success":true}"#,dedupeKey:"t1"))
    ])
    try confirm(.toolFinished)
    var updates = store.islandUpdates().makeAsyncIterator()
    let working = try #require(try await updates.next()?.rows.first)
    #expect(!working.turnFinished && working.lastReply == nil)
    try store.write([.event(.init(session:id,sequence:4,timestamp:3000,kind:.assistant,text:"synthetic reply",dedupeKey:"r1"))])
    try confirm(.turnFinished)
    var finished: IndexedIslandSession?
    while let row = try await updates.next()?.rows.first {
        if row.turnFinished { finished = row; break }
    }
    #expect(finished?.status == .running && finished?.lastReply == "synthetic reply" && finished?.turnFinishedAt == 3000)
    // The Done banner's readout is available before the silence window.
    let row = try #require(finished)
    #expect(try store.islandTurnReadout(id,from:2000,through:3000,promptEventID:row.promptReference?.eventID) != nil)
}

@Test("ISL-60: bookkeeping records written right after a callback stay covered by it")
func callbackCoversImmediateBookkeeping() {
    let f = AttentionFixture()
    // Copilot writes `hook.end` about 5 ms after its notice; Claude writes its
    // stop summary about 12 ms after Stop; Codex writes task_complete after Stop.
    var state = f.started(), monitor = IslandMonitor()
    state.apply([.init(f.session,at:f.at(101),kind:.attention)],now:f.at(101.1))
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running,activity:101_005))
    #expect(monitor.needsYou.map(\.id) == [f.session])
    var fresh = IslandMonitor(), second = f.started()
    _ = f.use(second,in:&fresh)
    _ = fresh.ingest(f.snapshot(.running))
    second.apply([.init(f.session,at:f.at(100.9),kind:.stop)],now:f.at(101))
    _ = f.use(second,in:&fresh)
    let r2 = fresh.ingest(f.snapshot(.running,activity:100_913,turnFinished:true))
    #expect(r2 && fresh.mode == .done)
}

@Test("ISL-60: a notice from a CLI that died at its prompt does not stay Needs you")
func staleNoticeOnDeadSessionExpires() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    state.apply([.init(f.session,at:f.at(101),kind:.attention)],now:f.at(101.1))
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.waiting))
    #expect(monitor.needsYou.count == 1)
    // Hours later the index has expired the pending tool; nothing answered it.
    state.apply([],now:f.at(101 + 3 * 3600))
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.unknown))
    #expect(monitor.needsYou.isEmpty && monitor.working.isEmpty && monitor.mode == .idle)
    // An unindexed session whose notice expired is not Running either.
    let other = SessionKey(agent:.claudeCode,nativeID:"synthetic-unindexed-expired")
    var lone = IslandConnections(), quiet = IslandMonitor()
    lone.apply([.init(other,at:f.at(99),kind:.start),.init(other,at:f.at(100),kind:.attention)],now:f.at(100.1))
    _ = f.use(lone,in:&quiet)
    _ = quiet.ingest(IslandIndexSnapshot(rows:[],eligibleConnections:[other]))
    #expect(quiet.needsYou.count == 1)
    lone.apply([],now:f.at(100 + IslandConnections.attentionLifetime + 1))
    _ = f.use(lone,in:&quiet)
    #expect(quiet.needsYou.isEmpty && quiet.working.isEmpty)
}

@Test("ISL-60: a blocked Stop withdraws its early Done; the real end is announced")
func blockedStopAnnouncesTheRealEnd() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running))
    _ = monitor.ingest(f.snapshot(.running,turnFinished:true))
    state.apply([.init(f.session,at:f.at(101),kind:.stop)],now:f.at(101.1))
    let early = f.use(state,in:&monitor)
    #expect(early && monitor.mode == .done)
    // Another Stop hook blocked the end; the same prompt keeps working.
    let continued = monitor.ingest(f.snapshot(.running,activity:105_000))
    #expect(!continued && monitor.banner == nil && monitor.mode == .working)
    let r1 = monitor.ingest(f.snapshot(.running,activity:108_000,turnFinished:true))
    #expect(!r1)
    state.apply([.init(f.session,at:f.at(108.1),kind:.stop)],now:f.at(108.2))
    let real = f.use(state,in:&monitor)
    #expect(real && monitor.mode == .done)
}

@Test("ISL-60: a stop after a newer Connected prompt does not finish the lagging indexed turn")
func laterTurnStopDoesNotConfirmEarlierTurn() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running))
    _ = monitor.ingest(f.snapshot(.running,turnFinished:true))
    // The index still holds turn A; Connected already saw prompt B and its stop.
    state.apply([.init(f.session,at:f.at(110),kind:.prompt),.init(f.session,at:f.at(111),kind:.stop)],now:f.at(111.1))
    let announced = f.use(state,in:&monitor)
    #expect(!announced && monitor.banner == nil)
}

@Test("ISL-60: a short continuation after a blocked Stop gets its real Done; a slow hook's summary does not")
func shortContinuationAfterBlockedStop() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running))
    _ = monitor.ingest(f.snapshot(.running,turnFinished:true))
    state.apply([.init(f.session,at:f.at(101),kind:.stop)],now:f.at(101.1))
    let early = f.use(state,in:&monitor)
    #expect(early)
    // A slow third-party Stop hook: only its summary line moves the activity.
    let slow = monitor.ingest(f.snapshot(.running,activity:104_000,turnFinished:true,finishedAt:100_900))
    #expect(!slow && monitor.mode == .done)
    // A blocked Stop whose continuation ends in one record: a later turn end.
    let coalesced = monitor.ingest(f.snapshot(.running,activity:104_200,turnFinished:true,finishedAt:104_200))
    #expect(!coalesced && monitor.banner == nil)
    state.apply([.init(f.session,at:f.at(104.21),kind:.stop)],now:f.at(104.3))
    let real = f.use(state,in:&monitor)
    #expect(real && monitor.mode == .done)
}

@Test("ISL-60: a quick answer clears Needs you")
func quickAnswerClearsNotice() {
    let f = AttentionFixture()
    var state = f.started(), monitor = IslandMonitor()
    state.apply([.init(f.session,at:f.at(101),kind:.attention)],now:f.at(101.1))
    _ = f.use(state,in:&monitor)
    _ = monitor.ingest(f.snapshot(.running))
    #expect(monitor.needsYou.count == 1)
    _ = monitor.ingest(f.snapshot(.running,activity:101_600))   // denied or interrupted 0.6 s later
    #expect(monitor.needsYou.isEmpty)
}
