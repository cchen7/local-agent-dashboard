import ADCore
import ADIsland
import ADStore
import Foundation
import Testing

@Test("ISL-11: the tool label does not move a credential assignment away from the start of its source")
func maskToolTargetBeforeJoiningTheToolName() {
    let raw = IndexedIslandSession(id: .init(agent:.claudeCode,nativeID:"example"),status:.running,
        title:nil,project:nil,prompt:nil,tool:"Bash",lastReply:nil,started:nil,activity:nil,
        toolTarget:"export DEMO_TOKEN=syntheticShouldNeverBeShown")
    let rendered = IslandCard(raw).tool
    #expect(rendered?.hasPrefix("Bash · export DEMO_TOKEN=") == true)
    #expect(rendered?.contains("syntheticShouldNeverBeShown") == false)
}

@Test("ISL-11: a card shows a session's new text, and an unchanged session keeps its card")
func monitorRebuildsOnlyChangedCards() {
    func row(_ id: String, title: String) -> IndexedIslandSession {
        .init(id:.init(agent:.claudeCode,nativeID:id),status:.running,title:title,project:nil,
              prompt:nil,tool:nil,lastReply:nil,started:10,activity:30)
    }
    var monitor = IslandMonitor()
    monitor.ingest([row("a",title:"First title"),row("b",title:"Other title")])
    monitor.ingest([row("a",title:"Second title"),row("b",title:"Other title")])
    #expect(Set(monitor.live.compactMap(\.title)) == ["Second title","Other title"])
}

@Test("SEC-7: changing the exclusions on a running Monitor applies the new rules at once")
func monitorRebuildsExclusionRulesWhenTheyChange() {
    let now = Date(), id = SessionKey(agent:.claudeCode,nativeID:"connected")
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:"/example/work",tty:nil)
    var state = IslandConnections()
    state.apply([.init(id,at:now,kind:.start,terminal:terminal),.init(id,at:now,kind:.prompt)],now:now)
    let registrations = [AgentKind.claudeCode:UUID()]
    var monitor = IslandMonitor()
    func visible(_ exclusions: [String], home: String? = nil) -> Bool {
        monitor.useConnections(state,registrations:registrations,exclusions:exclusions,home:home)
        _ = monitor.ingest(IslandIndexSnapshot(rows:[],eligibleConnections:[id]))
        return monitor.live.map(\.id) == [id]
    }
    #expect(visible([]))
    #expect(!visible(["/example/work"]))
    #expect(visible(["/example/other"]))
    #expect(visible(["~/work"],home:"/other"))
    #expect(!visible(["~/work"],home:"/example"))
    // A home-relative rule without a home is invalid, so nothing is permitted.
    #expect(!visible(["~/work"]))
    #expect(visible([]))
}

@Test("ISL-11: a card shows a session's text in its new spelling, as masking compares characters")
func monitorRebuildsACardForAnotherSpelling() {
    func row(_ title: String) -> IndexedIslandSession {
        .init(id:.init(agent:.claudeCode,nativeID:"a"),status:.running,title:title,project:nil,
              prompt:nil,tool:nil,lastReply:nil,started:10,activity:30)
    }
    let composed = "Caf\u{e9} notes", decomposed = "Cafe\u{301} notes"
    #expect(composed == decomposed)  // Equal as Swift strings, but not the same characters.
    var monitor = IslandMonitor()
    monitor.ingest([row(composed)])
    monitor.ingest([row(decomposed)])
    #expect(monitor.live.first?.title.map { Array($0.unicodeScalars) } == Array(decomposed.unicodeScalars))
}

@Test("SEC-7: exclusions in another Unicode spelling are rules of their own, as rules compare characters")
func monitorRebuildsExclusionRulesForAnotherSpelling() {
    let now = Date(), id = SessionKey(agent:.claudeCode,nativeID:"connected")
    let composed = "/example/caf\u{e9}", decomposed = "/example/cafe\u{301}"
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:decomposed,tty:nil)
    var state = IslandConnections()
    state.apply([.init(id,at:now,kind:.start,terminal:terminal),.init(id,at:now,kind:.prompt)],now:now)
    let registrations = [AgentKind.claudeCode:UUID()]
    var monitor = IslandMonitor()
    func visible(_ exclusions: [String]) -> Bool {
        monitor.useConnections(state,registrations:registrations,exclusions:exclusions,home:nil)
        _ = monitor.ingest(IslandIndexSnapshot(rows:[],eligibleConnections:[id]))
        return monitor.live.map(\.id) == [id]
    }
    #expect(composed == decomposed)
    #expect(visible([composed]))
    #expect(!visible([decomposed]))
}

@Test("SEC-7: a home folder in another Unicode spelling makes a ~/ rule of its own")
func monitorRebuildsExclusionRulesForAnotherHomeSpelling() {
    let now = Date(), id = SessionKey(agent:.claudeCode,nativeID:"connected")
    let composed = "/Users/caf\u{e9}", decomposed = "/Users/cafe\u{301}"
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:decomposed + "/work",tty:nil)
    var state = IslandConnections()
    state.apply([.init(id,at:now,kind:.start,terminal:terminal),.init(id,at:now,kind:.prompt)],now:now)
    let registrations = [AgentKind.claudeCode:UUID()]
    var monitor = IslandMonitor()
    func visible(home: String) -> Bool {
        monitor.useConnections(state,registrations:registrations,exclusions:["~/work"],home:home)
        _ = monitor.ingest(IslandIndexSnapshot(rows:[],eligibleConnections:[id]))
        return monitor.live.map(\.id) == [id]
    }
    #expect(composed == decomposed)
    #expect(visible(home:composed))
    #expect(!visible(home:decomposed))
}

@Test func indexSnapshotsDoNotInventApprovalOrReplayCompletion() throws {
    func row(_ id: String, _ status: SessionStatus) -> IndexedIslandSession {
        .init(id: .init(agent: .codex, nativeID: id), status: status, title: id, project: nil,
              prompt: nil, tool: nil, lastReply: nil, started: 10, activity: 30)
    }
    var monitor = IslandMonitor()
    let initial = monitor.ingest([row("older", .failed), row("A", .running), row("B", .waiting)])
    #expect(!initial)
    #expect(monitor.mode == .working)
    #expect(monitor.live.map(\.id.nativeID) == ["A", "B"])
    let changed = monitor.ingest([row("A", .completed), row("B", .failed)])
    #expect(changed)
    #expect(monitor.mode == .failed)
    let unchanged = monitor.ingest([row("A", .completed), row("B", .failed)])
    #expect(!unchanged)
    monitor.dismissBanner()
    #expect(monitor.mode == .idle)
}

@Test("ISL-4: only a turn in progress keeps the collapsed Island working")
func waitingAndIdleConnectedSessionsDoNotKeepTheIslandWorking() {
    func row(_ id: String, _ status: SessionStatus) -> IndexedIslandSession {
        .init(id: .init(agent: .claudeCode, nativeID: id), status: status, title: id, project: nil,
              prompt: nil, tool: nil, lastReply: nil, started: 10, activity: 30)
    }
    func replyWait(_ id: String) -> IndexedIslandSession {
        .init(id: .init(agent: .claudeCode, nativeID: id), status: .waiting, title: id, project: nil,
              prompt: nil, tool: nil, lastReply: nil, started: 10, activity: 30, turnEnded: true)
    }
    var monitor = IslandMonitor()
    monitor.ingest([replyWait("reply"), replyWait("other")])
    #expect(monitor.live.count == 2)          // still listed in the Monitor
    #expect(monitor.working.isEmpty)
    #expect(monitor.mode == .idle)
    monitor.ingest([replyWait("reply"), row("other", .running)])
    #expect(monitor.mode == .working)
    #expect(monitor.working.map(\.id.nativeID) == ["other"])
    // A silent tool call or a permission prompt is still inside the turn.
    monitor.ingest([replyWait("reply"), row("tool", .waiting)])
    #expect(monitor.mode == .working)
    #expect(monitor.working.map(\.id.nativeID) == ["tool"])
    // A started Connected session with no prompt after the index is not working.
    let now = Date(), id = SessionKey(agent:.claudeCode,nativeID:"connected")
    var state = IslandConnections()
    state.apply([.init(id,at:now,kind:.start,terminal:nil)],now:now)
    var connected = IslandMonitor()
    connected.useConnections(state,registrations:[.claudeCode:UUID()],exclusions:[],home:nil)
    connected.ingest(IslandIndexSnapshot(rows:[],eligibleConnections:[id]))
    #expect(connected.live.map(\.id) == [id])
    #expect(connected.mode == .idle)
}

private struct BannerTurnFixture {
    let session = SessionKey(agent:.claudeCode,nativeID:"synthetic-failure-jump")
    let now = Date(timeIntervalSince1970:100)
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:"/example/work",tty:nil,
                                        process:.init(pid:42,startedAtMicros:12_000_000))
    let registrations = [AgentKind.claudeCode:UUID()]

    func connections(startFromPrompt offset: Int) -> IslandConnections {
        var state = IslandConnections()
        state.apply([.init(session,at:now.addingTimeInterval(Double(offset) / 1000),kind:.start,terminal:terminal)],
                    now:now.addingTimeInterval(1))
        return state
    }

    func snapshot(_ status: SessionStatus, allowed: Bool = true, withPrompt: Bool = true,
                  turnEnded: Bool = false, confirmed: Bool = true) -> IslandIndexSnapshot {
        .init(rows:[.init(id:session,status:status,title:"Synthetic task",project:nil,prompt:"Synthetic prompt",tool:nil,
                          lastReply:status == .failed ? "Synthetic failure" : "Synthetic reply",started:nil,activity:100_900,
                          promptTime:withPrompt ? 100_000 : nil,turnEnded:turnEnded,
                          promptReference:withPrompt ? .init(sequence:1,eventID:5,key:"synthetic-prompt") : nil,
                          statusConfirmed:confirmed)],
              eligibleConnections:allowed ? [session] : [])
    }
}

@Test("ISL-61: a failed turn can jump only when the captured start predates the indexed prompt",
      arguments: [-1, 0, 1])
func failureJumpRequiresAnEarlierTerminalStart(offset: Int) {
    let fixture = BannerTurnFixture()
    let connections = fixture.connections(startFromPrompt:offset)
    var monitor = IslandMonitor()
    monitor.useConnections(connections,registrations:fixture.registrations,exclusions:[],home:nil)
    let seeded = monitor.ingest(fixture.snapshot(.running))
    let failed = monitor.ingest(fixture.snapshot(.failed))
    #expect(!seeded && failed)
    #expect(monitor.banner?.reply == "Synthetic failure")
    #expect(monitor.bannerJump?.terminal == (offset < 0 ? fixture.terminal : nil))
    monitor.dismissBanner()
    #expect(monitor.bannerJump == nil)
}

@Test("ISL-61: without indexed prompt evidence or an eligible connection, display the failure without a jump")
func failureJumpNeedsPromptAndPrivacyProof() {
    let fixture = BannerTurnFixture()
    for (allowed, withPrompt) in [(true, false),(false, true)] {
        var monitor = IslandMonitor()
        monitor.useConnections(fixture.connections(startFromPrompt:-10),registrations:fixture.registrations,
                               exclusions:[],home:nil)
        _ = monitor.ingest(fixture.snapshot(.running,allowed:allowed,withPrompt:withPrompt))
        let failed = monitor.ingest(fixture.snapshot(.failed,allowed:allowed,withPrompt:withPrompt))
        #expect(failed)
        #expect(monitor.banner?.status == .failed && monitor.bannerJump == nil)
    }
}

@Test("ISL-61: privacy revocation, an end or a same-process restart cannot rebind the old banner")
func failureJumpRevocationIsPermanentForTheBanner() {
    let fixture = BannerTurnFixture()
    for boundary in [IslandConnectionEvent.Kind.end, .start, nil] {
        var monitor = IslandMonitor()
        var state = fixture.connections(startFromPrompt:-10)
        monitor.useConnections(state,registrations:fixture.registrations,exclusions:[],home:nil)
        _ = monitor.ingest(fixture.snapshot(.running))
        _ = monitor.ingest(fixture.snapshot(.failed))
        #expect(monitor.bannerJump?.terminal == fixture.terminal)

        if let boundary {
            let later = fixture.now.addingTimeInterval(2)
            state.apply([.init(fixture.session,at:later,kind:boundary,
                              terminal:boundary == .start ? fixture.terminal : nil)],now:later)
            monitor.useConnections(state,registrations:fixture.registrations,exclusions:[],home:nil)
        } else {
            monitor.useConnections(state,registrations:fixture.registrations,exclusions:["/example/work"],home:nil)
        }
        #expect(monitor.bannerJump == nil)
        monitor.useConnections(state,registrations:fixture.registrations,exclusions:[],home:nil)
        _ = monitor.ingest(fixture.snapshot(.failed))
        #expect(monitor.bannerJump == nil)
    }
}

@Test("ISL-60: a confirmed waiting turn keeps its terminal when that same Done normalizes to completed")
func doneBannerKeepsItsOriginalTargetThroughStatusRefresh() throws {
    let fixture = BannerTurnFixture()
    let connections = fixture.connections(startFromPrompt:-10)
    var monitor = IslandMonitor()
    monitor.useConnections(connections,registrations:fixture.registrations,exclusions:[],home:nil)
    _ = monitor.ingest(fixture.snapshot(.running))
    let done = monitor.ingest(fixture.snapshot(.waiting,turnEnded:true))
    let target = try #require(monitor.bannerJump)
    #expect(done && monitor.mode == .done && target.terminal == fixture.terminal)
    let repeatDone = monitor.ingest(fixture.snapshot(.completed))
    #expect(!repeatDone && monitor.bannerJump == target)
    monitor.dismissBanner()
    #expect(monitor.bannerJump == nil)
}

@Test("ISL-60: Observe or an unconfirmed completion cannot offer a historical jump")
func doneBannerNeedsConfirmedConnectedEvidence() {
    let fixture = BannerTurnFixture()
    var observe = IslandMonitor()
    _ = observe.ingest(fixture.snapshot(.running))
    let done = observe.ingest(fixture.snapshot(.completed))
    #expect(done && observe.banner?.reply == "Synthetic reply" && observe.bannerJump == nil)
    var connected = IslandMonitor()
    connected.useConnections(fixture.connections(startFromPrompt:-10),registrations:fixture.registrations,
                             exclusions:[],home:nil)
    _ = connected.ingest(fixture.snapshot(.running))
    let unconfirmed = connected.ingest(fixture.snapshot(.completed,confirmed:false))
    #expect(!unconfirmed && connected.banner == nil && connected.bannerJump == nil)
    let confirmed = connected.ingest(fixture.snapshot(.completed))
    #expect(confirmed && connected.bannerJump?.terminal == fixture.terminal)
}

@Test("ISL-60: a newer connected prompt or a replacement start invalidates the Done target")
func doneBannerDoesNotInheritTheNextTurnTarget() {
    let fixture = BannerTurnFixture()
    for kind in [IslandConnectionEvent.Kind.prompt,.start,.end] {
        var state = fixture.connections(startFromPrompt:-10)
        var monitor = IslandMonitor()
        monitor.useConnections(state,registrations:fixture.registrations,exclusions:[],home:nil)
        _ = monitor.ingest(fixture.snapshot(.running))
        _ = monitor.ingest(fixture.snapshot(.completed))
        #expect(monitor.bannerJump != nil)
        let later = fixture.now.addingTimeInterval(2)
        state.apply([.init(fixture.session,at:later,kind:kind,terminal:kind == .start ? fixture.terminal : nil)],now:later)
        monitor.useConnections(state,registrations:fixture.registrations,exclusions:[],home:nil)
        #expect(monitor.bannerJump == nil)
        _ = monitor.ingest(fixture.snapshot(.completed))
        #expect(monitor.bannerJump == nil)
    }
}

@Test func oneCompactCardFitsWithFixedControlsOnTheSmallestDisplay() {
    let display = CGRect(x:0, y:0, width:1024, height:640)
    let visible = CGRect(x:0, y:64, width:1024, height:552)
    let earsHeight: CGFloat = 24
    let ideal = earsHeight + IslandMonitorLayout.height(cardCount:1,compact:true)
    let fit = IslandFit(display:display, visible:visible, center:display.midX, desired:.init(width:660,height:ideal))
    #expect(IslandMonitorLayout.prefersCompact(displayHeight:display.height,heightBelowEars:fit.frame.height-earsHeight))
    // Keep 34 pt filters + 44 pt card + 38 pt footer below the ears.
    #expect(fit.frame.height - earsHeight == 116)
    #expect(IslandMonitorLayout.showsSessionRows(cardCount:1,heightBelowEars:fit.frame.height-earsHeight,compact:true))
}

@Test("ISL-84: three full cards must fit below the ears and pinned controls")
func monitorUsesCompactRowsAtTheThreeCardBoundary() {
    #expect(IslandMonitorLayout.prefersCompact(displayHeight:759.5,heightBelowEars:450))
    #expect(IslandMonitorLayout.prefersCompact(displayHeight:800,heightBelowEars:290.5))
    // 34 pt filters + 38 pt footer + three 70 pt cards + two 5 pt gaps.
    #expect(!IslandMonitorLayout.prefersCompact(displayHeight:760,heightBelowEars:292))
}

@Test("ISL-82: the summary replaces a list that cannot show two complete compact cards")
func crowdedMonitorKeepsItsActionsWithoutClippingASecondCard() {
    #expect(!IslandMonitorLayout.showsSessionRows(cardCount:30,heightBelowEars:164.5,compact:true))
    #expect(IslandMonitorLayout.showsSessionRows(cardCount:30,heightBelowEars:165,compact:true))
    #expect(IslandMonitorLayout.showsSessionRows(cardCount:1,heightBelowEars:116,compact:true))
    #expect(!IslandMonitorLayout.showsSessionRows(cardCount:1,heightBelowEars:115.5,compact:true))
    #expect(!IslandMonitorLayout.showsSessionRows(cardCount:2,heightBelowEars:216.5,compact:false))
    #expect(IslandMonitorLayout.showsSessionRows(cardCount:2,heightBelowEars:217,compact:false))
}

@Test func frameFitsRealDisplayCoordinatesIncludingLeftAndBottomDock() {
    for size in [CGSize(width: 1024, height: 640), CGSize(width: 2560, height: 1440)] {
        let display = CGRect(origin: .init(x: -size.width, y: 105), size: size)
        for dock in [CGRect(x: display.minX+66, y: display.minY, width: size.width-66, height: size.height-30),
                     CGRect(x: display.minX,y: display.minY+80,width: size.width,height: size.height-110)] {
            let fit = IslandFit(display: display, visible: dock, center: display.midX, desired: .init(width: 660, height: 900))
            #expect(display.contains(fit.frame))
            #expect(fit.frame.maxY == display.maxY)
            #expect(fit.frame.minY >= dock.minY+12)
            #expect(fit.frame.height <= display.height*0.8)
        }
    }
}

@Test("Observe reads the latest prompt and preserves a quiet session's terminal transition", .timeLimit(.minutes(1)))
func observeTracksOnlySeenTerminalRows() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("island-"+UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try AgentStore(databaseURL:dir.appendingPathComponent("index.sqlite"))
    let source = try store.upsertSource(.init(agent:.codex,label:"Synthetic",rootURL:dir))
    let active = SessionKey(agent:.codex,nativeID:"active"), historical = SessionKey(agent:.codex,nativeID:"old")
    try store.write([
        .session(.init(key:active,sourceID:source,environment:"Local",title:"A",startedAt:1,lastEventAt:4,status:.running)),
        .session(.init(key:historical,sourceID:source,environment:"Local",title:"H",startedAt:1,lastEventAt:4,status:.completed)),
        .event(.init(session:active,sequence:1,timestamp:2,kind:.user,text:"first",dedupeKey:"a1")),
        .event(.init(session:active,sequence:2,timestamp:3,kind:.assistant,text:"previous turn",dedupeKey:"a2")),
        .event(.init(session:active,sequence:3,timestamp:4,kind:.user,text:"current",dedupeKey:"a3"))])
    var updates = store.islandUpdates().makeAsyncIterator()
    let initial = try #require(try await updates.next()).rows
    #expect(initial.map(\.id) == [active])
    #expect(initial.first?.prompt == "current")
    try store.write([.session(.init(key:active,sourceID:source,environment:"Local",lastEventAt:4,status:.completed))])
    let end = try #require(try await updates.next()).rows
    #expect(end.count == 1)
    #expect(end.first?.status == .completed)
    #expect(end.first?.lastReply == nil)
}

@Test("A confirmed turn-end can wait for reply before the same turn becomes completed; sound only once")
func waitingForNextPromptFinishesExactlyOnce() {
    func row(_ status: SessionStatus, turnEnded: Bool = false) -> IndexedIslandSession {
        .init(id:.init(agent:.copilot,nativeID:"test"),status:status,title:nil,project:nil,
              prompt:"API_TOKEN=do-not-show-abcdef",tool:nil,lastReply:"done",started:nil,activity:nil,turnEnded:turnEnded)
    }
    var state = IslandMonitor()
    _ = state.ingest([row(.running)])
    #expect(state.live.first?.prompt?.contains("do-not-show") == false)
    let ended = state.ingest([row(.waiting,turnEnded:true)])
    #expect(ended)
    #expect(state.mode == .done)
    let rerun = state.ingest([row(.completed)])
    #expect(!rerun)
    #expect(state.mode == .done)
}

@Test("Coalesced turns show the new completion once, after its status is confirmed")
func coalescedTurnDoesNotInheritThePreviousCompletion() {
    let id = SessionKey(agent:.copilot,nativeID:"synthetic")
    func row(_ prompt: Int64, status: SessionStatus, ended: Bool = false,
             confirmed: Bool = true) -> IndexedIslandSession {
        .init(id:id,status:status,title:nil,project:nil,prompt:"same words",tool:nil,lastReply:nil,started:nil,activity:100,
              promptTime:100,turnEnded:ended,promptReference:.init(sequence:7,eventID:prompt,key:"fixture-\(prompt)"),
              statusConfirmed:confirmed)
    }
    var monitor = IslandMonitor()
    let initial = monitor.ingest([row(1,status:.running)])
    let first = monitor.ingest([row(1,status:.waiting,ended:true)])
    #expect(!initial && first)
    #expect(monitor.banner?.promptReference?.eventID == 1)

    // The parser inserted a prompt and reply, and the previous status is
    // still waitingForReply. There is no intervening observed running row.
    let dirty = monitor.ingest([row(2,status:.waiting,ended:true,confirmed:false)])
    #expect(!dirty)
    #expect(monitor.banner == nil)
    let second = monitor.ingest([row(2,status:.waiting,ended:true)])
    #expect(second)
    #expect(monitor.banner?.promptReference?.eventID == 2)
    let repeatCompletion = monitor.ingest([row(2,status:.completed)])
    #expect(!repeatCompletion)
}

@Test("Confirming a historical waiting status after subscription does not replay a Done banner")
func initialDirtyStatusSeedsWithoutReplayingHistory() {
    let id = SessionKey(agent:.copilot,nativeID:"synthetic-history")
    func row(_ prompt: Int64, confirmed: Bool, ended: Bool) -> IndexedIslandSession {
        .init(id:id,status:.waiting,title:nil,project:nil,prompt:nil,tool:nil,lastReply:nil,started:nil,activity:100,
              promptTime:100,turnEnded:ended,promptReference:.init(sequence:7,eventID:prompt,key:"fixture-\(prompt)"),
              statusConfirmed:confirmed)
    }
    var monitor = IslandMonitor()
    let dirty = monitor.ingest([row(1,confirmed:false,ended:false)])
    let refreshed = monitor.ingest([row(1,confirmed:true,ended:true)])
    #expect(!dirty && !refreshed && monitor.banner == nil)
    let newTurn = monitor.ingest([row(2,confirmed:true,ended:true)])
    #expect(newTurn)
}

@Test("A confirmed banner reads only the current turn's reply or failed tool evidence", .timeLimit(.minutes(1)))
func confirmedBannerDoesNotReplayPreviousReplyWithSameSequence() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("island-reply-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let store = try AgentStore(databaseURL:dir.appendingPathComponent("index.sqlite"))
    let source = try store.upsertSource(.init(agent:.codex,label:"Synthetic",rootURL:dir))
    let id = SessionKey(agent:.codex,nativeID:"same-sequence")
    func confirm(_ status: SessionStatus, _ reason: String) throws {
        let item = try #require(try store.statusWork(at:100_000).first)
        _ = try store.applyStatuses([.init(id:item.id,revision:item.revision,status:status,reason:reason,nextAt:nil)])
    }
    try store.write([
        .session(.init(key:id,sourceID:source,environment:"Local",startedAt:1,lastEventAt:7000,status:.running)),
        .event(.init(session:id,sequence:7,timestamp:7000,kind:.assistant,text:"previous turn",dedupeKey:"older-reply")),
        .event(.init(session:id,sequence:7,timestamp:7000,kind:.user,text:"new prompt",dedupeKey:"new-prompt"))
    ])
    try confirm(.running,"recentActivity")
    var updates = store.islandUpdates().makeAsyncIterator()
    let collected = try await updates.next()
    let before = try #require(collected?.rows.first)
    let prompt = try #require(before.promptReference)
    #expect(prompt.key == "new-prompt")
    try store.write([.event(.init(session:id,sequence:8,timestamp:7000,kind:.toolResult,
                                 metadataJSON:#"{"success":true}"#,dedupeKey:"current-success"))])
    let pending = try await updates.next()
    #expect(pending?.rows.first?.statusConfirmed == false)
    try confirm(.waiting,"waitingForReply")
    let completion = try await updates.next()
    #expect(completion?.rows.first?.turnEnded == true)
    #expect(completion?.rows.first?.lastReply == nil)

    try store.write([
        .event(.init(session:id,sequence:9,timestamp:7000,kind:.toolResult,text:"synthetic write failed",
                     metadataJSON:#"{"success":false}"#,dedupeKey:"failed-result")),
        .event(.init(session:id,sequence:10,timestamp:7000,kind:.toolResult,text:"ignore successful output",
                     metadataJSON:#"{"success":true}"#,dedupeKey:"successful-result"))
    ])
    try confirm(.failed,"toolResultError")
    var failure: IndexedIslandSession?
    while let row = try await updates.next()?.rows.first {
        if row.status == .failed && row.statusConfirmed { failure = row; break }
    }
    #expect(failure?.lastReply == "synthetic write failed")
    #expect(try store.islandTurnReadout(id,from:7000,through:7000,promptEventID:prompt.eventID) != nil)
    #expect(try store.islandTurnReadout(id,from:7000,through:7000,promptEventID:prompt.eventID-1) == nil)
}

@Test("Banner totals come from this session after this prompt; coarse usage never masquerades as a turn")
func turnReadoutKeepsScopeAndUnknowns() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("island-turn-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let store = try AgentStore(databaseURL:dir.appendingPathComponent("index.sqlite"))
    let src = try store.upsertSource(.init(agent:.codex,label:"Example",rootURL:dir))
    let key = SessionKey(agent:.codex,nativeID:"S"), other = SessionKey(agent:.codex,nativeID:"T")
    try store.write([
        .session(.init(key:key,sourceID:src,environment:"Local",startedAt:1,lastEventAt:8000,status:.completed)),
        .session(.init(key:other,sourceID:src,environment:"Local",startedAt:1)),
        .event(.init(session:key,sequence:3,timestamp:5000,kind:.user,text:"invented",dedupeKey:"u")),
        .tokens(.init(session:key,timestamp:3000,counts:.init(output:500),dedupeKey:"before")),
        .tokens(.init(session:key,timestamp:6000,counts:.init(inputFresh:12,cacheRead:3,output:2),dedupeKey:"inside")),
        .tokens(.init(session:other,timestamp:6000,counts:.init(output:900),dedupeKey:"not-mine")),
        .event(.init(session:key,sequence:4,timestamp:6500,kind:.toolCall,toolName:"Edit",dedupeKey:"edit",
                     toolAction:.init(files:[.init(path:"file.txt",operation:.edit,added:4,removed:1)])))])
    let result = try #require(try store.islandTurnReadout(key,from:5000,through:8000))
    #expect(result.elapsed == 3)
    #expect(result.tokens == 17)
    #expect(result.estimatedMicroUSD == nil)
    #expect(result.editedFiles == 1)
    #expect(result.addedLines == 4)
    #expect(result.removedLines == 1)
    #expect(try store.islandTurnReadout(key,from:3000,through:8000) == nil)
    try store.write([.tokens(.init(session:key,timestamp:7500,counts:.init(output:99),precision:.checkpoint,dedupeKey:"coarse"))])
    #expect(try store.islandTurnReadout(key,from:5000,through:8000)?.tokens == nil)
}

@Test("A previous turn with the same millisecond must never contribute to the last prompt")
func sameMillisecondTurnUsesRecordedOrder() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("island-collision-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:dir) }
    let store = try AgentStore(databaseURL:dir.appendingPathComponent("index.sqlite"))
    let src = try store.upsertSource(.init(agent:.copilot,label:"Example",rootURL:dir))
    _ = try store.activatePricing { input, _ in
        .init(microUSD:input.counts.output * 10,status:.priced,basis:.init(reference:"example-price",bytes:Data([1])))
    }
    for (i, missingOrder) in ([nil, 10] as [Int64?]).enumerated() {
        let key = SessionKey(agent:.copilot,nativeID:"collision-\(i)")
        func edit(_ seq: Int64, _ name: String, _ added: Int64) -> NormalizedRecord {
            .event(.init(session:key,sequence:seq,timestamp:5000,kind:.toolCall,toolName:"Edit",
                         dedupeKey:"\(i)-\(name)",toolAction:.init(files:[.init(path:name,operation:.edit,added:added,removed:1)])))
        }
        func usage(_ seq: Int64?, _ output: Int64, _ name: String) -> NormalizedRecord {
            .tokens(.init(session:key,timestamp:5000,model:"example",counts:.init(output:output),
                          dedupeKey:"\(i)-\(name)",sourceSequence:seq))
        }
        try store.write([
            .session(.init(key:key,sourceID:src,environment:"Local",lastEventAt:8000,status:.completed)),
            edit(9,"previous-file",120), edit(10,"same-seq-before-prompt",12),
            usage(9,120,"previous-usage"),
            .event(.init(session:key,sequence:10,timestamp:5000,kind:.user,text:"new turn",dedupeKey:"\(i)-prompt")),
            edit(10,"same-seq-after-prompt",4), usage(11,4,"this-turn")
        ])
        let known = try #require(try store.islandTurnReadout(key,from:5000,through:8000))
        #expect(known.tokens == 4 && known.estimatedMicroUSD == 40)
        #expect(known.editedFiles == 1 && known.addedLines == 4 && known.removedLines == 1)
        try store.write([usage(missingOrder,1,"ambiguous")])
        let ambiguous = try #require(try store.islandTurnReadout(key,from:5000,through:8000))
        #expect(ambiguous.tokens == nil && ambiguous.estimatedMicroUSD == nil)
        #expect(ambiguous.editedFiles == 1 && ambiguous.addedLines == 4)
    }
}
