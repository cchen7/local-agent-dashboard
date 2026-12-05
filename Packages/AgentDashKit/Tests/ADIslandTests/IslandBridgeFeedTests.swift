import ADBridgeKit
import ADCore
import ADIsland
import ADStore
import Foundation
import Testing

private struct Fixture {
    let home: URL, root: URL
    init() throws {
        // Use the physical path: /var and /tmp may be symlinks on macOS, and
        // agent-side recording intentionally rejects a symlink in any component.
        home = URL(fileURLWithPath:"/private/tmp",isDirectory:true).appendingPathComponent(UUID().uuidString)
        root = home.appendingPathComponent(".agent-dashboard/island")
        for d in [home, home.appendingPathComponent(".agent-dashboard"),root,root.appendingPathComponent("events"),root.appendingPathComponent("sessions")] {
            try FileManager.default.createDirectory(at:d,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        let url = root.appendingPathComponent("installer-status.json")
        let data = try JSONSerialization.data(withJSONObject:["v":1,"updatedAt":"2030-01-02T00:00:00Z","agents":[
            ["agent":"claude","state":"installed","configPath":"~/.claude/settings.json"],
            ["agent":"copilot","state":"notInstalled","configPath":"~/.copilot/hooks/agent-dashboard.json"]]])
        guard FileManager.default.createFile(atPath:url.path,contents:data,attributes:[.posixPermissions:0o600]) else { throw BridgeFailure.io }
    }
    func record(_ callback: String, at: Date, cwd: String = "/example/work", program: String? = "Apple_Terminal") throws {
        let bytes = try JSONSerialization.data(withJSONObject:["session_id":"example","hook_event_name":callback,"cwd":cwd])
        let parsed = try BridgeInput.event(agent:.claude,callback:callback,input:bytes,
                environment:program.map { ["TERM_PROGRAM":$0] } ?? [:],tty:"/dev/ttys991",now:at)
        let item = try #require(parsed)
        try IslandSpool(directory:root).record(item)
    }
}
private actor Reports {
    var latest: IslandBridgeUpdate?, stopped = false
    func record(_ update: IslandBridgeUpdate) { latest = update }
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
    #expect(throws:BridgeFailure.changed) { try spool.pulse(owner:UUID()) }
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

@Test func selectedSpoolDropsOldTerminalAndDirectoryWhenNewerBoundaryArrivesOutOfOrder() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let at = Date().addingTimeInterval(-10), id = SessionKey(agent:.claudeCode,nativeID:"example")
    let spool = try IslandSpool(selectedDirectory:f.root, hostHome:f.home)
    let reports = Reports()
    // Drain the queue first: the app must restore both the prompt and the
    // originating start on launch, with the start's own timestamp intact.
    try f.record("SessionStart",at:at)
    try f.record("UserPromptSubmit",at:at.addingTimeInterval(4))
    _ = try spool.consumeEvents()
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
    monitor.useConnections(noHint,agents:[.claudeCode],exclusions:["/example/restricted"],home:nil)
    #expect(monitor.live.isEmpty) // The old cwd cannot permit an unindexed card.

    try f.record("SessionStart",at:at.addingTimeInterval(2),cwd:"/example/restricted",program:"iTerm.app")
    try #require(await eventually {
        let session = await reports.latest?.connections.active[id]
        return session?.prompted == true && session?.terminal?.bundleID == "com.googlecode.iterm2"
    })
    let restricted = try #require(await reports.latest?.connections)
    monitor.useConnections(restricted,agents:[.claudeCode],exclusions:["/example/restricted"],home:nil)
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
    spool.releaseHeartbeat(owner:UUID())
    #expect(FileManager.default.fileExists(atPath:heartbeat.path))
    reader.cancel(); await reader.value
    #expect(!FileManager.default.fileExists(atPath:heartbeat.path))
}

@Test func sameMillisecondStartsSuppressTerminalAfterSpoolCompactionAndRestart() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let at = Date(timeIntervalSince1970:floor(Date().timeIntervalSince1970) - 3)
    let id = SessionKey(agent:.claudeCode,nativeID:"example")
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    try f.record("SessionStart",at:at.addingTimeInterval(0.0001))
    try f.record("SessionStart",at:at.addingTimeInterval(0.0004),program:nil)
    try f.record("UserPromptSubmit",at:at.addingTimeInterval(1))
    let downloaded = try spool.consumeEvents().events
    let liveStarts = downloaded.filter { $0.event == .sessionStart }
    #expect(liveStarts.count == 2 && Set(liveStarts.map(\.timestamp)).count == 1)
    let journal = try spool.sessionSnapshot()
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
    _ = try spool.consumeEvents()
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
    let initialBanner = monitor.ingest([row])
    #expect(!initialBanner)
    let terminal = IslandTerminalRecord(bundleID:"com.apple.Terminal",directory:"/example/private",tty:nil)
    state.apply([.init(id,at:now,kind:.start,terminal:terminal),.init(id,at:now,kind:.prompt),
                 .init(other,at:now,kind:.start,terminal:terminal)],now:now)
    monitor.useConnections(state,agents:[.claudeCode,.copilot],exclusions:[],home:nil)
    #expect(monitor.live.count == 2)
    #expect(monitor.live.first(where:{$0.id == id})?.indexed == true)
    #expect(monitor.live.first(where:{$0.id == id})?.status == .running)
    #expect(monitor.live.first(where:{$0.id == other})?.indexed == false)
    monitor.useConnections(state,agents:[.claudeCode,.copilot],exclusions:["/example/private"],home:nil)
    #expect(monitor.live.map(\.id) == [id] && monitor.live.first?.terminal == nil)
    state.apply([.init(id,at:now,kind:.end)],now:now)
    monitor.useConnections(state,agents:[.claudeCode],exclusions:[],home:nil)
    #expect(monitor.live.isEmpty && monitor.banner == nil)
    monitor.useConnections(.init(),agents:[],exclusions:[],home:nil)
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
    monitor.useConnections(connections,agents:[.claudeCode],exclusions:[],home:nil)
    #expect(monitor.banner == nil)
    #expect(monitor.live.first?.status == .running)

    // The indexed terminal snapshot may reach the observer after the hook.
    // It still cannot replace the newer Connected prompt with an old banner.
    _ = monitor.ingest([row(.running)])
    let late = monitor.ingest([row(.completed)])
    #expect(!late && monitor.banner == nil)
}
