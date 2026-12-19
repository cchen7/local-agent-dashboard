import ADBridgeKit
import ADCore
import ADIsland
import ADStore
import Darwin
import Foundation
import Synchronization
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
    /// `others` also installs Copilot or Codex.
    func publish(_ active: UUID?, others: [BridgeAgent:UUID] = [:]) throws {
        let url = root.appendingPathComponent("installer-status.json"), pending = root.appendingPathComponent(UUID().uuidString)
        var row = ["agent":"claude","state":active == nil ? "notInstalled" : "installed","configPath":"~/.claude/settings.json"]
        row["installationID"] = active?.uuidString
        var rows = [row,["agent":"copilot","state":"notInstalled","configPath":"~/.copilot/hooks/agent-dashboard.json"]]
        for (agent,id) in others {
            rows.removeAll { $0["agent"] == agent.rawValue }
            rows.append(["agent":agent.rawValue,"state":"installed","configPath":agent.configPath,"installationID":id.uuidString])
        }
        let data = try JSONSerialization.data(withJSONObject:["v":1,"updatedAt":"2030-01-02T00:00:00Z","agents":rows])
        defer { try? FileManager.default.removeItem(at:pending) }
        guard FileManager.default.createFile(atPath:pending.path,contents:data,attributes:[.posixPermissions:0o600]),
              rename(pending.path,url.path) == 0 else { throw BridgeFailure.io }
    }
    func record(_ callback: String, at: Date, agent: BridgeAgent = .claude, session: String = "example",
                cwd: String = "/example/work", program: String? = "Apple_Terminal", installation override: UUID? = nil,
                sessionToken: String? = nil) throws {
        var input: [String:Any] = [agent == .copilot ? "sessionId" : "session_id":session,"cwd":cwd]
        if agent != .copilot { input["hook_event_name"] = callback }
        let bytes = try JSONSerialization.data(withJSONObject:input)
        var env = program.map { ["TERM_PROGRAM":$0] } ?? [:]
        env["ITERM_SESSION_ID"] = sessionToken
        env["TERM_SESSION_ID"] = sessionToken
        let parsed = try BridgeInput.event(agent:agent,installationID:override ?? installation,callback:callback,input:bytes,
                environment:env,tty:"/dev/ttys991",now:at)
        let item = try #require(parsed)
        try IslandSpool(directory:root).record(item)
    }
}
private actor Reports {
    var latest: IslandBridgeUpdate?, stopped = false, count = 0
    var error: String?
    func record(_ update: IslandBridgeUpdate) { latest = update; count += 1 }
    func fail(_ error: any Error) { self.error = String(describing:error) }
    func stop() { stopped = true }
}
private func eventually(within limit: Duration = .seconds(3), _ predicate: @Sendable () async -> Bool) async -> Bool {
    let end = ContinuousClock.now.advanced(by:limit)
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

@Test("NFR-7: a hook event reaches the App once, not once for every refresh it causes",
      .timeLimit(.minutes(1)))
func oneHookEventLeadsToOneReport() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let spool = try IslandSpool(selectedDirectory:f.root, hostHome:f.home), reports = Reports()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { await reports.record($0) } } catch {}
    }
    defer { reader.cancel() }
    try #require(await eventually { await reports.latest != nil })
    try await Task.sleep(for:.milliseconds(300))
    let before = await reports.count
    let id = SessionKey(agent:.claudeCode,nativeID:"example")
    try f.record("SessionStart",at:Date())
    try #require(await eventually { await reports.latest?.connections.active[id] != nil })
    // Publishing the event and deleting it once consumed both signal the
    // folder; only the refresh that applied it changed anything.
    try await Task.sleep(for:.milliseconds(300))
    #expect(await reports.count == before + 1)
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

/// The feed's reads of a selected lane's request folder, seen through its probe.
private final class PermissionReads: Sendable {
    private let reads = Mutex<[(kind: IslandBridgeFeed.PermissionRead, requests: [UUID])]>([])
    private let request = Mutex<UUID?>(nil)
    func count(_ kind: IslandBridgeFeed.PermissionRead) -> Int { reads.withLock { $0.filter { $0.kind == kind }.count } }
    func last(_ kind: IslandBridgeFeed.PermissionRead) -> [UUID]? { reads.withLock { $0.last { $0.kind == kind }?.requests } }
    var published: UUID? { request.withLock { $0 } }
    /// Records a read and returns how many reads of its kind there have been.
    func record(_ kind: IslandBridgeFeed.PermissionRead, _ requests: [BridgePermissionRequest]) -> Int {
        reads.withLock { $0.append((kind,requests.map(\.id))); return $0.filter { $0.kind == kind }.count }
    }
    func publish(_ id: UUID?) { request.withLock { $0 = id } }
}

private func runPermissionFeed(_ f: Fixture, reports: Reports,
                               probe: @escaping @Sendable (IslandBridgeFeed.PermissionRead, [BridgePermissionRequest]) -> Void
                                   = { _,_ in }) throws -> Task<Void, Never> {
    for name in ["requests","responses"] {
        try FileManager.default.createDirectory(at:f.root.appendingPathComponent(name),withIntermediateDirectories:false,
                                                attributes:[.posixPermissions:0o700])
    }
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
    let intents = AsyncStream<IslandPermissionQualification.Intent>.makeStream()
    return Task {
        do {
            try await IslandBridgeFeed.$permissionReadProbe.withValue(probe) {
                try await IslandBridgeFeed.runPermissionQualification(spool,intents:intents.stream,completed:{ _,_ in }) {
                    await reports.record($0)
                }
            }
        } catch { await reports.fail(error) }
        await reports.stop()
    }
}

@Test("NFR-I1, NFR-7: permission requests appear, leave and expire without polling the request folder",
      .timeLimit(.minutes(1)))
func permissionFeedFollowsRequestFolderAndDeadlines() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let reports = Reports()
    let feed = try runPermissionFeed(f,reports:reports)
    defer { feed.cancel() }
    try #require(await eventually { await reports.latest != nil })
    let box = try IslandPermissionMailbox(directory:f.root)
    @Sendable func approvals() async -> [UUID]? { await reports.latest?.qualificationApprovals.map(\.id) }

    // This review window lasts about 30 s, so only the folder change can clear it.
    let removed = try #require(try box.open(sessionID:"example",islandSeconds:60,hookSeconds:35))
    try #require(await eventually { await approvals() == [removed.request.id] })
    try box.discard(removed)
    try #require(await eventually { await approvals() == [] })

    // A short hook wait leaves about two seconds; its expiry changes no file.
    let expiring = try #require(try box.open(sessionID:"example",islandSeconds:60,hookSeconds:7))
    try #require(await eventually { await approvals() == [expiring.request.id] })
    try #require(await eventually { await approvals() == [] })
    #expect(Date() >= expiring.request.expires)
}

@Test("NFR-7: a selected permission lane reads its request folder once, then only when the folder changes",
      .timeLimit(.minutes(1)))
func permissionFeedDoesNotReadAnIdleRequestFolder() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let reports = Reports(), reads = PermissionReads()
    let feed = try runPermissionFeed(f,reports:reports) { _ = reads.record($0,$1) }
    defer { feed.cancel() }
    try #require(await eventually { await reports.latest != nil && reads.count(.watch) > 0 })
    // Reports read the folder too. Past the first two-second pulse, an idle
    // lane is read by neither; the 40 ms poll this replaced read it 25 times a second.
    try await Task.sleep(for:.milliseconds(300))
    let reported = reads.count(.report)
    try await Task.sleep(for:.seconds(2.5))
    #expect(reads.count(.watch) == 1)
    #expect(reads.count(.report) == reported)

    let box = try IslandPermissionMailbox(directory:f.root)
    @Sendable func approvals() async -> [UUID]? { await reports.latest?.qualificationApprovals.map(\.id) }
    let pending = try #require(try box.open(sessionID:"example",islandSeconds:60,hookSeconds:35))
    try #require(await eventually { await approvals() == [pending.request.id] })
    try box.discard(pending)
    try #require(await eventually { await approvals() == [] })
    try await Task.sleep(for:.milliseconds(300))
    let watched = reads.count(.watch), settled = reads.count(.report)
    #expect(watched > 1)
    try await Task.sleep(for:.seconds(1))
    #expect(reads.count(.watch) == watched)
    #expect(reads.count(.report) == settled)
}

@Test("NFR-I1: the feed watches its request folder before its first read, so a request published right after it is read",
      .timeLimit(.minutes(1)))
func permissionFeedWatchesItsRequestFolderBeforeTheFirstRead() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let reports = Reports(), reads = PermissionReads()
    let feed = try runPermissionFeed(f,reports:reports) { kind, requests in
        guard reads.record(kind,requests) == 1, kind == .watch,
              let box = try? IslandPermissionMailbox(directory:f.root) else { return }
        reads.publish(try? box.open(sessionID:"example",islandSeconds:60,hookSeconds:35)?.request.id)
    }
    defer { feed.cancel() }
    try #require(await eventually { reads.published != nil })
    let published = try #require(reads.published)
    // The first read listed nothing, so no deadline follows it, and a report's
    // own read is not a watch read. Only the folder watch can cause this read.
    #expect(await eventually { reads.last(.watch) == [published] })
}

/// Runs the feed on `lane` over a synthetic spool, and returns it with the
/// mailbox that publishes the lane's requests.
private func runLaneFeed(_ f: Fixture, lane: BridgePermissionLane, reports: Reports) async throws
    -> (feed: Task<Void, Never>, box: IslandPermissionMailbox) {
    let feed: Task<Void, Never>
    switch lane {
    case .codexShell:
        let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home)
        let intents = AsyncStream<IslandPermissionQualification.Intent>.makeStream()
        feed = Task {
            do {
                try await IslandBridgeFeed.runCodexShell(spool,intents:intents.stream,completed:{ _,_ in }) { await reports.record($0) }
            } catch { await reports.fail(error) }
            await reports.stop()
        }
    default: feed = try runPermissionFeed(f,reports:reports)
    }
    guard await eventually({ await reports.latest != nil }) else { feed.cancel(); throw BridgeFailure.io }
    return (feed,try IslandPermissionMailbox(directory:f.root,lane:lane))
}

private func openRequest(_ box: IslandPermissionMailbox, lane: BridgePermissionLane, now: Date = .now) throws -> BridgePermissionRequest {
    let pending: IslandPermissionMailbox.Pending?
    if lane == .codexShell {
        let owner = try #require(try box.currentRespondOwner())
        let process = try #require(BridgeProcessIdentity.running(getpid()))
        pending = try box.open(sessionID:"example",islandSeconds:6,hookSeconds:11,kind:.codexShellNotice,
                               expectedOwner:owner,sourceProcess:process,now:now)
    } else {
        pending = try box.open(sessionID:"example",islandSeconds:60,hookSeconds:35,now:now)
    }
    return try #require(pending).request
}

@Test("NFR-I1, NFR-7: a request that is still valid reappears after a lifecycle refresh met a stale heartbeat",
      .timeLimit(.minutes(1)), arguments: [BridgePermissionLane.codexShell, .fixture])
func permissionFeedRestoresARequestAfterTheHeartbeatGap(_ lane: BridgePermissionLane) async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let reports = Reports()
    let (feed,box) = try await runLaneFeed(f,lane:lane,reports:reports)
    defer { feed.cancel() }
    let request = try openRequest(box,lane:lane)
    @Sendable func visible() async -> Bool {
        await reports.latest?.qualificationApprovals.contains(where:{ $0.id == request.id }) == true
    }
    try #require(await eventually { await visible() })
    try await Task.sleep(for:.milliseconds(120))

    // A lifecycle refresh reports the request folder on its own. With a stale
    // heartbeat nothing is listed, though no request file changed. A reader pulse
    // between aging the heartbeat and the refresh would keep it listed: age it again.
    let heartbeat = f.root.appendingPathComponent("heartbeat")
    @Sendable func heartbeatAge() -> TimeInterval {
        let modified = (try? FileManager.default.attributesOfItem(atPath:heartbeat.path)[.modificationDate]) as? Date
        return modified.map { Date().timeIntervalSince($0) } ?? .infinity
    }
    var hidden = false
    for _ in 0..<4 where !hidden {
        try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(-10)],ofItemAtPath:heartbeat.path)
        try f.record("SessionStart",at:.now)
        hidden = await eventually(within:.seconds(1)) { await !visible() }
    }
    try #require(hidden)

    // The reader pulses again. No request file changes; the feed has to look again,
    // which it does within about half a second while the heartbeat is stale.
    try #require(await eventually { heartbeatAge() < 3 })
    #expect(request.expires > Date())
    #expect(await eventually(within:.seconds(2)) { await visible() },
            "The request was still valid and its reader live again, but did not reappear")
}

@Test("NFR-I1: a request whose start is a moment away appears at its start, with no file change to prompt it",
      .timeLimit(.minutes(1)), arguments: [BridgePermissionLane.codexShell, .fixture])
func permissionFeedListsARequestAtItsStart(_ lane: BridgePermissionLane) async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let reports = Reports()
    let (feed,box) = try await runLaneFeed(f,lane:lane,reports:reports)
    defer { feed.cancel() }
    let request = try openRequest(box,lane:lane,now:.now.addingTimeInterval(1))
    @Sendable func visible() async -> Bool {
        await reports.latest?.qualificationApprovals.contains(where:{ $0.id == request.id }) == true
    }
    // The file is complete, but the request is not current yet.
    try await Task.sleep(for:.milliseconds(300))
    #expect(await !visible())
    #expect(await eventually { await visible() }, "The request did not appear when it started")
    #expect(Date() >= request.issued)
}

@Test("NFR-I1: replacing a permission lane's request folder ends the feed with changed, so the App sees the error",
      .timeLimit(.minutes(1)), arguments: [BridgePermissionLane.codexShell, .fixture])
func permissionFeedEndsWithChangedWhenItsRequestFolderIsReplaced(_ lane: BridgePermissionLane) async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let reports = Reports()
    let (feed,_) = try await runLaneFeed(f,lane:lane,reports:reports)
    defer { feed.cancel() }
    // Give the folder watch time to register before the folder is replaced.
    try await Task.sleep(for:.milliseconds(200))
    #expect(await !reports.stopped)

    let name = lane == .codexShell ? "codex-notices" : "requests"
    try FileManager.default.moveItem(at:f.root.appendingPathComponent(name),to:f.home.appendingPathComponent("moved-" + name))
    try FileManager.default.createDirectory(at:f.root.appendingPathComponent(name),withIntermediateDirectories:false,
                                            attributes:[.posixPermissions:0o700])
    try #require(await eventually { await reports.stopped }, "The feed kept running on a replaced request folder")
    #expect(await reports.error == String(describing:BridgeFailure.changed))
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

@Test("DEV-172: Codex and Copilot hook events join their own agents' sessions")
func codexAndCopilotEventsJoinTheirOwnAgentsSessions() async throws {
    let f = try Fixture(); defer { try? FileManager.default.removeItem(at:f.home) }
    let codex = UUID(), copilot = UUID(), at = Date().addingTimeInterval(-2)
    try f.publish(f.installation,others:[.codex:codex,.copilot:copilot])
    // Own session IDs, so swapping the two agents' mappings changes the keys.
    try f.record("SessionStart",at:at,agent:.codex,session:"codex-example",installation:codex)
    try f.record("sessionStart",at:at,agent:.copilot,session:"copilot-example",installation:copilot)
    let spool = try IslandSpool(selectedDirectory:f.root,hostHome:f.home), reports = Reports()
    let reader = Task {
        do { try await IslandBridgeFeed.run(spool) { await reports.record($0) } } catch {}
    }
    defer { reader.cancel() }
    let expected: Set = [SessionKey(agent:.codex,nativeID:"codex-example"),SessionKey(agent:.copilot,nativeID:"copilot-example")]
    try #require(await eventually {
        guard let active = await reports.latest?.connections.active else { return false }
        return Set(active.keys) == expected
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
