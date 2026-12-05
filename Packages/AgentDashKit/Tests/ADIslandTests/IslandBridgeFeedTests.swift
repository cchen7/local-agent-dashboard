import ADBridgeKit
import ADCore
import ADIsland
import ADStore
import Darwin
import Foundation
import Testing

private struct Fixture {
    let home: URL, root: URL
    let installation = UUID()
    init() throws {
        // Use the physical path: /var and /tmp may be symlinks on macOS, and
        // agent-side recording intentionally rejects a symlink in any component.
        home = URL(fileURLWithPath:"/private/tmp",isDirectory:true).appendingPathComponent(UUID().uuidString)
        root = home.appendingPathComponent(".agent-dashboard/island")
        for d in [home, home.appendingPathComponent(".agent-dashboard"),root,root.appendingPathComponent("events"),root.appendingPathComponent("sessions")] {
            try FileManager.default.createDirectory(at:d,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        try publish(installation)
    }
    func publish(_ active: UUID?) throws {
        let url = root.appendingPathComponent("installer-status.json"), pending = root.appendingPathComponent(UUID().uuidString)
        var row = ["agent":"claude","state":active == nil ? "notInstalled" : "installed","configPath":"~/.claude/settings.json"]
        row["installationID"] = active?.uuidString
        let data = try JSONSerialization.data(withJSONObject:["v":1,"updatedAt":"2030-01-02T00:00:00Z","agents":[
            row,
            ["agent":"copilot","state":"notInstalled","configPath":"~/.copilot/hooks/agent-dashboard.json"]]])
        defer { try? FileManager.default.removeItem(at:pending) }
        guard FileManager.default.createFile(atPath:pending.path,contents:data,attributes:[.posixPermissions:0o600]),
              rename(pending.path,url.path) == 0 else { throw BridgeFailure.io }
    }
    func record(_ callback: String, at: Date, cwd: String = "/example/work", program: String? = "Apple_Terminal",
                installation override: UUID? = nil, sessionToken: String? = nil) throws {
        let bytes = try JSONSerialization.data(withJSONObject:["session_id":"example","hook_event_name":callback,"cwd":cwd])
        var env = program.map { ["TERM_PROGRAM":$0] } ?? [:]
        env["ITERM_SESSION_ID"] = sessionToken
        env["TERM_SESSION_ID"] = sessionToken
        let parsed = try BridgeInput.event(agent:.claude,installationID:override ?? installation,callback:callback,input:bytes,
                environment:env,tty:"/dev/ttys991",now:at)
        let item = try #require(parsed)
        try IslandSpool(directory:root).record(item)
    }
}
private actor Reports {
    var latest: IslandBridgeUpdate?, stopped = false
    var error: String?
    func record(_ update: IslandBridgeUpdate) { latest = update }
    func fail(_ error: any Error) { self.error = String(describing:error) }
    func stop() { stopped = true }
}
private func eventually(_ predicate: @Sendable () async -> Bool) async -> Bool {
    let end = ContinuousClock.now.advanced(by:.seconds(3))
    while ContinuousClock.now < end {
        if await predicate() { return true }
        try? await Task.sleep(for:.milliseconds(15))
    }
    return false
}

@Test func selectedSpoolRestoresSnapshotReceivesLiveEventsAndStopsOnRemoval() async throws {
    let fixture = try Fixture(); defer { try? FileManager.default.removeItem(at:fixture.home) }
    let start = Date().addingTimeInterval(-2), id = SessionKey(agent:.claudeCode,nativeID:"example")
    try fixture.record("SessionStart", at:start)
    // No queued event: this card can only be restored from the private session journal.
    _ = try IslandSpool(directory:fixture.root).consumeEvents()
    let spool = try IslandSpool(selectedDirectory:fixture.root, hostHome:fixture.home)
    let identity = try spool.selectedIdentity(), reports = Reports()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { update in await reports.record(update) } }
        catch { /* Replacing the granted folder invalidates this reader. */ }
        await reports.stop()
    }
    defer { reader.cancel() }
    try #require(await eventually { await reports.latest?.connections.active[id]?.terminal?.tty == "/dev/ttys991" })
    #expect(throws:BridgeFailure.changed) { try spool.acquireReader() }
    try fixture.record("UserPromptSubmit",at:start.addingTimeInterval(1))
    try #require(await eventually { await reports.latest?.connections.active[id]?.prompted == true })
    try fixture.record("SessionEnd",at:start.addingTimeInterval(2))
    try #require(await eventually { await reports.latest?.connections.endedAt(id) != nil })
    #expect(await reports.latest?.connections.active[id] == nil)
    let moved = fixture.home.appendingPathComponent("removed")
    try FileManager.default.moveItem(at:fixture.root,to:moved)
    try FileManager.default.createDirectory(at:fixture.root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    try #require(await eventually { await reports.stopped })
    #expect(throws:BridgeFailure.changed) { try IslandSpool(selectedDirectory:fixture.root,hostHome:fixture.home,identity:identity) }
    #expect(throws:BridgeFailure.changed) { try spool.consumeEvents() }
    #expect(!FileManager.default.fileExists(atPath:fixture.root.appendingPathComponent("heartbeat").path))
}

@Test func unrelatedOrSymlinkedFolderCannotBeConsumedEvenWithMatchingNames() throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let wrong = f.home.appendingPathComponent("other")
    try FileManager.default.createDirectory(at:wrong,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    #expect(throws:BridgeFailure.changed) { try IslandSpool(selectedDirectory:wrong,hostHome:f.home) }
    let moved = f.home.appendingPathComponent("real-directory")
    try FileManager.default.moveItem(at:f.root,to:moved)
    try FileManager.default.createSymbolicLink(at:f.root,withDestinationURL:moved)
    #expect(throws:(any Error).self) { try IslandSpool(selectedDirectory:f.root,hostHome:f.home) }
    #expect(throws:BridgeFailure.changed) { try IslandSpool(selectedDirectory:moved,hostHome:f.home) }
}

@Test("ISL-52: the projected iTerm2 GUID belongs only to its recorded start")
func selectedSpoolKeepsTheStableITermGUIDOnlyUntilTheNextStart() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    let guid = UUID(), id = SessionKey(agent:.claudeCode,nativeID:"example")
    let start = Date().addingTimeInterval(-3)
    try f.record("SessionStart",at:start,program:"iTerm.app",sessionToken:"w9t3p1:"+guid.uuidString)
    _ = try IslandSpool(directory:f.root).consumeEvents()
    let reports = Reports()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { await reports.record($0) } } catch {}
    }
    defer { reader.cancel() }
    try #require(await eventually { await reports.latest?.connections.active[id]?.terminal?.iTermSessionGUID == guid })

    try f.record("UserPromptSubmit",at:start.addingTimeInterval(1),program:"iTerm.app",sessionToken:"w9t8p0:"+UUID().uuidString)
    try #require(await eventually { await reports.latest?.connections.active[id]?.prompted == true })
    #expect(await reports.latest?.connections.active[id]?.terminal?.iTermSessionGUID == guid)

    try f.record("SessionStart",at:start.addingTimeInterval(2),program:"iTerm.app")
    try #require(await eventually {
        let terminal = await reports.latest?.connections.active[id]?.terminal
        return terminal?.tty == "/dev/ttys991" && terminal?.iTermSessionGUID == nil
    })
    reader.cancel(); await reader.value
}

@Test func selectedSpoolDropsOldTerminalAndDirectoryWhenNewerBoundaryArrivesOutOfOrder() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let at = Date().addingTimeInterval(-10), id = SessionKey(agent:.claudeCode,nativeID:"example")
    let spool = try IslandSpool(selectedDirectory:f.root, hostHome:f.home)
    let reports = Reports()
    // Drain the queue first: the app must restore both the prompt and the
    // originating start on launch, with the start's own timestamp intact.
    try f.record("SessionStart",at:at)
    try f.record("UserPromptSubmit",at:at.addingTimeInterval(4))
    _ = try IslandSpool(directory:f.root).consumeEvents()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { await reports.record($0) } } catch {}
    }
    defer { reader.cancel() }
    try #require(await eventually {
        let session = await reports.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal?.directory == "/example/work"
    })
    // The end occurred before the new prompt but reaches the app after it.
    try f.record("SessionEnd",at:at.addingTimeInterval(1))
    try #require(await eventually {
        let session = await reports.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal == nil
    })
    let noHint = try #require(await reports.latest?.connections)
    var monitor = IslandMonitor()
    let active = [AgentKind.claudeCode:f.installation]
    monitor.useConnections(noHint,registrations:active,exclusions:["/example/restricted"],home:nil)
    _ = monitor.ingest(IslandIndexSnapshot(rows:[],eligibleConnections:[id]))
    #expect(monitor.live.isEmpty) // The old cwd cannot permit an unindexed card.

    try f.record("SessionStart",at:at.addingTimeInterval(2),cwd:"/example/restricted",program:"iTerm.app")
    try #require(await eventually {
        let session = await reports.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal?.bundleID == "com.googlecode.iterm2"
    })
    let restricted = try #require(await reports.latest?.connections)
    monitor.useConnections(restricted,registrations:active,exclusions:["/example/restricted"],home:nil)
    _ = monitor.ingest(IslandIndexSnapshot(rows:[],eligibleConnections:[id]))
    #expect(monitor.live.isEmpty)

    try f.record("SessionStart",at:at.addingTimeInterval(3),program:nil)
    try #require(await eventually {
        let session = await reports.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal == nil
    })
    reader.cancel(); await reader.value

    let restored = Reports()
    let reopened = Task {
        do { try await IslandBridgeFeed.run(spool) { await restored.record($0) } } catch {}
    }
    defer { reopened.cancel() }
    try #require(await eventually {
        let session = await restored.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal == nil
    })
    reopened.cancel(); await reopened.value
}

@Test func normalDisconnectReleasesOnlyTheLiveReadersHeartbeat() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let spool = try IslandSpool(selectedDirectory:f.root, hostHome:f.home)
    let reports = Reports(), heartbeat = f.root.appendingPathComponent("heartbeat")
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { update in await reports.record(update) } } catch {}
    }
    defer { reader.cancel() }
    try #require(await eventually { await reports.latest != nil })
    #expect(throws:BridgeFailure.changed) { try spool.acquireReader() }
    #expect(FileManager.default.fileExists(atPath:heartbeat.path))
    reader.cancel(); await reader.value
    #expect(!FileManager.default.fileExists(atPath:heartbeat.path))
}

@Test func staleHeartbeatDoesNotHandTheQueueToAnotherLiveReader() throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    let secondSpool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    let heartbeat = f.root.appendingPathComponent("heartbeat")
    try f.record("SessionStart",at:.now)

    do {
        let first = try spool.acquireReader()
        defer { withExtendedLifetime(first) {} }
        try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(-15)],ofItemAtPath:heartbeat.path)
        #expect(throws:BridgeFailure.changed) { try secondSpool.acquireReader() }
        #expect(throws:BridgeFailure.unowned) { try secondSpool.consumeEvents() }
        #expect(FileManager.default.fileExists(atPath:heartbeat.path))
    }
    #expect(!FileManager.default.fileExists(atPath:heartbeat.path))
    let second = try secondSpool.acquireReader()
    #expect(try second.consumeEvents().events.map(\.event) == [.sessionStart])
    #expect(try second.consumeEvents().events.isEmpty)
}

@Test func reinstallDoesNotReviveTheOldJournalEvenWithALateCallback() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let id = SessionKey(agent:.claudeCode,nativeID:"example"), at = Date().addingTimeInterval(-5)
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    try f.record("SessionStart",at:at,cwd:"/example/old")
    _ = try IslandSpool(directory:f.root).consumeEvents()
    let reports = Reports()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { await reports.record($0) } }
        catch where !Task.isCancelled { await reports.fail(error) }
        catch {}
    }
    defer { reader.cancel() }
    try #require(await eventually { await reports.latest?.connections.active[id]?.terminal?.directory == "/example/old" })

    let fresh = UUID()
    try f.publish(nil)
    try f.publish(fresh)
    // The earlier helper might still hold the old registration. Even
    // a newer timestamp cannot replace the fresh epoch's journal.
    try f.record("SessionStart",at:at.addingTimeInterval(2),cwd:"/example/new",installation:fresh)
    try f.record("SessionStart",at:at.addingTimeInterval(3),cwd:"/example/old-late")
    let sawFresh = await eventually {
        let update = await reports.latest
        return update?.status.installations[.claude] == fresh
            && update?.connections.active[id]?.terminal?.directory == "/example/new"
    }
    let readerError = await reports.error
    try #require(sawFresh, "Reader error: \(readerError ?? "none")")
    reader.cancel(); _ = await reader.value

    let other = UUID()
    try f.publish(other) // A restart before any hook in the next registration.
    let restarted = Reports()
    let cold = Task { try? await IslandBridgeFeed.run(spool) { await restarted.record($0) } }
    defer { cold.cancel() }
    try #require(await eventually { await restarted.latest?.status.installations[.claude] == other })
    #expect(await restarted.latest?.connections.active.isEmpty == true)
    cold.cancel(); _ = await cold.value
}

@Test func sameMillisecondStartsSuppressTerminalAfterSpoolCompactionAndRestart() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let at = Date(timeIntervalSince1970:floor(Date().timeIntervalSince1970) - 3)
    let id = SessionKey(agent:.claudeCode,nativeID:"example")
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    try f.record("SessionStart",at:at.addingTimeInterval(0.0001))
    try f.record("SessionStart",at:at.addingTimeInterval(0.0004),program:nil)
    try f.record("UserPromptSubmit",at:at.addingTimeInterval(1))
    let downloaded = try IslandSpool(directory:f.root).consumeEvents().events
    let liveStarts = downloaded.filter { $0.event == .sessionStart }
    #expect(liveStarts.count == 2 && Set(liveStarts.map(\.timestamp)).count == 1)
    let journal = try IslandSpool(directory:f.root).sessionSnapshot()
    #expect(journal.map(\.event) == [.sessionStart,.sessionStart,.promptSubmit])

    let reports = Reports()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { await reports.record($0) } } catch {}
    }
    defer { reader.cancel() }
    try #require(await eventually {
        let session = await reports.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal == nil
    })
    try f.record("SessionStart",at:at.addingTimeInterval(2),program:"iTerm.app")
    try #require(await eventually { await reports.latest?.connections.active[id]?.terminal?.bundleID == "com.googlecode.iterm2" })
    reader.cancel(); await reader.value
}

@Test func connectedFeedExpiresTheStartEvenWithoutANewSpoolEvent() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let now = Date(), id = SessionKey(agent:.claudeCode,nativeID:"example")
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    try f.record("SessionStart",at:now.addingTimeInterval(-86_398))
    try f.record("UserPromptSubmit",at:now)
    _ = try IslandSpool(directory:f.root).consumeEvents()
    let reports = Reports()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { await reports.record($0) } } catch {}
    }
    defer { reader.cancel() }
    try #require(await eventually { await reports.latest?.connections.active[id]?.terminal?.bundleID == "com.apple.Terminal" })
    try #require(await eventually {
        let session = await reports.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal == nil
    })
    reader.cancel(); await reader.value
}

@Test func cardsJoinByAgentAndIDAndEndIsNeverATurnCompletion() {
    let now = Date(), id = SessionKey(agent:.claudeCode,nativeID:"same"), other = SessionKey(agent:.copilot,nativeID:"same")
    let row = IndexedIslandSession(id:id,status:.waiting,title:"Indexed",project:"Demo",prompt:nil,tool:nil,lastReply:nil,
                                  started:nil,activity:Int64(now.addingTimeInterval(-10).timeIntervalSince1970 * 1000))
    var monitor = IslandMonitor(), state = IslandConnections()
    let registrations = [AgentKind.claudeCode:UUID(), .copilot:UUID()]
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:"/example/private",tty:nil)
    state.apply([.init(id,at:now,kind:.start,terminal:terminal),.init(id,at:now,kind:.prompt),
                 .init(other,at:now,kind:.start,terminal:terminal)],now:now)
    monitor.useConnections(state,registrations:registrations,exclusions:[],home:nil)
    let initialBanner = monitor.ingest(IslandIndexSnapshot(rows:[row],eligibleConnections:[id,other]))
    #expect(!initialBanner)
    #expect(monitor.live.count == 2)
    #expect(monitor.live.first(where:{$0.id == id})?.indexed == true)
    #expect(monitor.live.first(where:{$0.id == id})?.status == .running)
    #expect(monitor.live.first(where:{$0.id == other})?.indexed == false)
    monitor.useConnections(state,registrations:registrations,exclusions:["/example/private"],home:nil)
    #expect(monitor.live.map(\.id) == [id] && monitor.live.first?.terminal == nil)
    state.apply([.init(id,at:now,kind:.end)],now:now)
    monitor.useConnections(state,registrations:registrations.filter { $0.key == .claudeCode },exclusions:[],home:nil)
    #expect(monitor.live.isEmpty && monitor.banner == nil)
    monitor.useConnections(.init(),registrations:[:],exclusions:[],home:nil)
    #expect(monitor.live.map(\.id) == [id] && monitor.live.first?.status == .waiting)
}

@Test func freshConnectedPromptDisplacesOnlyTheOlderIndexedCompletion() {
    let now = Date(), id = SessionKey(agent:.claudeCode,nativeID:"synthetic-finish")
    let indexedAt = Int64(now.addingTimeInterval(-2).timeIntervalSince1970 * 1000)
    func row(_ status: SessionStatus) -> IndexedIslandSession {
        .init(id:id,status:status,title:"Synthetic task",project:nil,prompt:nil,tool:nil,lastReply:"previous",
              started:nil,activity:indexedAt)
    }
    var monitor = IslandMonitor()
    _ = monitor.ingest([row(.running)])
    let completed = monitor.ingest([row(.completed)])
    #expect(completed && monitor.banner?.status == .completed)
    var connections = IslandConnections()
    connections.apply([.init(id,at:now,kind:.prompt)],now:now)
    monitor.useConnections(connections,registrations:[.claudeCode:UUID()],exclusions:[],home:nil)
    _ = monitor.ingest(IslandIndexSnapshot(rows:[row(.completed)],eligibleConnections:[id]))
    #expect(monitor.banner == nil)
    #expect(monitor.live.first?.status == .running)

    // The indexed terminal snapshot may reach the observer after the hook.
    // It still cannot replace the newer Connected prompt with an old banner.
    _ = monitor.ingest([row(.running)])
    let late = monitor.ingest([row(.completed)])
    #expect(!late && monitor.banner == nil)
}

@Test func indexedExclusionVetoesAnOtherwiseAllowedConnectedCwd() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let now = Date(), key = SessionKey(agent:.copilot,nativeID:"synthetic-changing-cwd")
    let store = try AgentStore(databaseURL:f.home.appendingPathComponent("index.sqlite"))
    let source = try store.upsertSource(.init(agent:.copilot,label:"Synthetic",rootURL:f.home))
    let exclusions = ["/example/private/**"]
    _ = try store.replaceSessionExclusions(exclusions,hostHome:nil)
    func indexed(_ cwd: String) throws {
        try store.write([.session(.init(key:key,sourceID:source,environment:"Synthetic",cwd:cwd,title:"Demo",status:.running))])
    }
    try indexed("/example/allowed")
    var state = IslandConnections()
    state.apply([.init(key,at:now,kind:.start,terminal:.init(bundleID:"com.apple.Terminal",directory:"/example/allowed",tty:nil))],now:now)
    var monitor = IslandMonitor()
    let registrations = [AgentKind.copilot:UUID()]
    monitor.useConnections(state,registrations:registrations,exclusions:exclusions,home:nil)
    #expect(monitor.live.isEmpty) // A new hook may not present a card before a privacy verdict.
    var updates = store.islandUpdates(including:[key]).makeAsyncIterator()
    let allowed = try #require(try await updates.next())
    _ = monitor.ingest(allowed)
    #expect(monitor.live.first?.terminal?.bundleID == "com.apple.Terminal")

    try indexed("/example/private/current")
    // The denial is durable but the asynchronous index snapshot has not
    // arrived. A brief detach/reentry cannot reuse the previous verdict.
    monitor.useConnections(.init(),registrations:[:],exclusions:exclusions,home:nil)
    monitor.useConnections(state,registrations:registrations,exclusions:exclusions,home:nil)
    #expect(monitor.live.isEmpty)
    let denied = try #require(try await updates.next())
    #expect(denied.rows.isEmpty && denied.withheldConnections == [key])
    _ = monitor.ingest(denied)
    #expect(monitor.live.isEmpty && monitor.banner == nil)
    monitor.useConnections(state,registrations:registrations,exclusions:exclusions,home:nil)
    #expect(monitor.live.isEmpty)
}

@Test func unchangedSessionKeysCannotCarryPrivacyAcrossAnInstallationOrStart() {
    let now = Date(), key = SessionKey(agent:.copilot,nativeID:"synthetic-rejoin")
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:"/example/old",tty:nil)
    var first = IslandConnections(), monitor = IslandMonitor()
    first.apply([.init(key,at:now,kind:.start,terminal:terminal)],now:now)
    let admitted = IslandIndexSnapshot(rows:[],eligibleConnections:[key])
    let old = [AgentKind.copilot:UUID()], fresh = [AgentKind.copilot:UUID()]
    monitor.useConnections(first,registrations:old,exclusions:[],home:nil)
    _ = monitor.ingest(admitted)
    #expect(monitor.live.map(\.id) == [key])
    monitor.useConnections(first,registrations:fresh,exclusions:[],home:nil)
    #expect(monitor.live.isEmpty)
    _ = monitor.ingest(admitted)
    #expect(monitor.live.map(\.id) == [key])
    let later = now.addingTimeInterval(1)
    first.apply([.init(key,at:later,kind:.start,terminal:terminal)],now:later)
    monitor.useConnections(first,registrations:fresh,exclusions:[],home:nil)
    #expect(monitor.live.isEmpty)
}
