@testable import ADBridgeKit
import Darwin
import Foundation
import Testing

private struct PermissionFixture {
    let home: URL
    let root: URL
    let readerSpool: IslandSpool
    let box: IslandPermissionMailbox

    init() throws {
        let fixtureHome = URL(fileURLWithPath:"/private/tmp",isDirectory:true).appendingPathComponent("adb-permission-test-"+UUID().uuidString)
        let fixtureRoot = fixtureHome.appendingPathComponent(".agent-dashboard/island")
        for dir in [fixtureHome,fixtureRoot.deletingLastPathComponent(),fixtureRoot]+["events","sessions","requests","responses"].map({
            fixtureRoot.appendingPathComponent($0)
        }) {
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        let status = BridgeInstallStatus(v:1,updatedAt:.now,agents:BridgeAgent.allCases.map {
            .init(agent:$0,state:.notInstalled,configPath:$0.configPath)
        })
        try BridgeDirectory.anchor(fixtureRoot,privateMode:true).put(BridgeJSON.encode(status),name:"installer-status.json")
        home = fixtureHome
        root = fixtureRoot
        readerSpool = try IslandSpool(selectedDirectory:fixtureRoot,hostHome:fixtureHome)
        box = try IslandPermissionMailbox(directory:fixtureRoot)
    }

    func responseDir() throws -> BridgeDirectory { try BridgeDirectory.anchor(root).child("responses",privateMode:true) }
    func cleanup() { try? FileManager.default.removeItem(at:home) }
}

@Test("BR-3: only the active reader can deliver a matching owner-only decision")
func permissionMailboxConsumesMatchingDecisionOnce() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    #expect(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35) == nil)
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35))
    let request = try #require(try reader.pendingPermissions().first)
    #expect(request.id == pending.request.id)
    let foreign = UUID().uuidString + ".json", responses = try f.responseDir()
    try responses.put(Data("wrong request".utf8),name:foreign)
    #expect(f.box.poll(pending) == .waiting)
    try reader.answerPermission(request,decision:.deny("API_TOKEN=synthetic-secret"))
    let name = request.id.uuidString + ".json"
    let reply = try #require(try responses.read(name))
    #expect(reply.mode == 0o600)
    #expect(!String(decoding:reply.data,as:UTF8.self).contains("synthetic-secret"))
    let anotherWaiter = try IslandPermissionMailbox(directory:f.root)
    #expect(anotherWaiter.poll(pending) == .released)
    #expect(throws: BridgeFailure.changed) { try anotherWaiter.discard(pending) }
    #expect(try responses.read(name)?.data == reply.data)
    #expect(f.box.poll(pending) == .decided(.deny("API_TOKEN=••••••")))
    #expect(try responses.read(name) == nil)
    #expect(try responses.read(foreign) != nil)
    try responses.put(reply.data,name:name)
    #expect(f.box.poll(pending) == .released)
    try f.box.discard(pending)
    #expect(try reader.pendingPermissions().isEmpty)
    #expect(try responses.read(foreign) != nil)
}

@Test("BR-3: an old heartbeat owner or expired hook deadline cannot approve")
func permissionMailboxBindsLivenessAndDeadline() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    var reader: IslandSpool.Reader? = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:60,hookSeconds:7))
    let request = try #require(try reader?.pendingPermissions().first)
    #expect((1.99...2.01).contains(request.expires.timeIntervalSince(request.issued)))
    try reader?.answerPermission(request,decision:.allowOnce)
    reader = nil
    #expect(f.box.poll(pending) == .released)
    let replacement = try f.readerSpool.acquirePermissionReader()
    #expect(try replacement.pendingPermissions().isEmpty)
    #expect(throws: BridgeFailure.changed) { try replacement.answerPermission(request,decision:.allowOnce) }
    let current = try #require(try f.box.open(sessionID:"fixture",islandSeconds:60,hookSeconds:7))
    let request2 = try #require(try replacement.pendingPermissions().first)
    try replacement.answerPermission(request2,decision:.allowOnce)
    #expect(f.box.poll(current,instant:current.deadline) == .released)
    #expect(try f.responseDir().read(request2.id.uuidString + ".json") != nil)
}

@Test("NFR-7: the request folder signals a publication and the inventory names the next deadline",
      .timeLimit(.minutes(1)))
func permissionMailboxSignalsChangesAndNextDeadline() async throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    var changes = try reader.permissionChanges().makeAsyncIterator()
    #expect(await changes.next() != nil)  // Yields once the folder is watched.
    #expect(try reader.permissionInventory() == .init(requests:[],recheck:nil))

    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35))
    #expect(await changes.next() != nil)
    let listed = try reader.permissionInventory()
    let request = try #require(listed.requests.first)
    #expect(listed.requests.count == 1 && request.id == pending.request.id)
    #expect(IslandPermissionMailbox.nextBoundary(of:[request],after:request.issued.addingTimeInterval(-1)) == request.issued)
    #expect(IslandPermissionMailbox.nextBoundary(of:[request],after:request.expires) == nil)

    // A listed request also leaves when the heartbeat turns stale, which changes
    // no request file, so look again at whichever comes first. Liveness counts
    // the heartbeat's whole seconds; an empty list needs no look at it.
    let heartbeat = f.root.appendingPathComponent("heartbeat").path
    func beat(_ date: Date) throws { try FileManager.default.setAttributes([.modificationDate:date],ofItemAtPath:heartbeat) }
    try beat(request.expires.addingTimeInterval(-2))
    #expect(try reader.permissionInventory(now:request.expires.addingTimeInterval(-1)) == .init(requests:[request],recheck:request.expires))
    #expect(try reader.permissionInventory(now:request.expires) == .init(requests:[],recheck:nil))
    let pulse = Date(timeIntervalSince1970:request.issued.timeIntervalSince1970.rounded(.down))
    try beat(pulse)
    #expect(try reader.permissionInventory(now:pulse.addingTimeInterval(1)) == .init(requests:[request],recheck:pulse.addingTimeInterval(5)))

    // A stale heartbeat changes no request file; the inventory asks to look again soon.
    try beat(Date().addingTimeInterval(-10))
    let stale = try reader.permissionInventory()
    #expect(stale.requests.isEmpty && (stale.recheck ?? .distantFuture) <= Date().addingTimeInterval(1))
    try reader.pulse()
    #expect(try reader.permissionInventory().requests.map(\.id) == [request.id])

    // Replacing the folder ends the signals, so the feed ends with `changed`.
    try FileManager.default.moveItem(at:f.root.appendingPathComponent("requests"),
                                     to:f.home.appendingPathComponent("replaced-requests"))
    while await changes.next() != nil {}
}

@Test("NFR-7: the Codex notice slot signals a notice, which stays listed until its expiry and no later",
      .timeLimit(.minutes(1)))
func codexNoticeSlotSignalsAndNamesItsExpiry() async throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireCodexShellReader()
    let codex = try IslandPermissionMailbox(directory:f.root,lane:.codexShell)
    let owner = try #require(try codex.currentRespondOwner())
    let process = try #require(BridgeProcessIdentity.running(getpid()))
    var changes = try reader.permissionChanges().makeAsyncIterator()
    #expect(await changes.next() != nil)
    #expect(try reader.permissionInventory() == .init(requests:[],recheck:nil))

    let pending = try #require(try codex.open(sessionID:"fixture",islandSeconds:6,hookSeconds:11,kind:.codexShellNotice,
                                            expectedOwner:owner,sourceProcess:process))
    #expect(await changes.next() != nil)
    let notice = try #require(try reader.permissionInventory().requests.first)
    #expect(notice.id == pending.request.id)

    // The notice expires within six seconds without changing a file.
    let heartbeat = f.root.appendingPathComponent("heartbeat").path
    try FileManager.default.setAttributes([.modificationDate:notice.expires.addingTimeInterval(-2)],ofItemAtPath:heartbeat)
    #expect(try reader.permissionInventory(now:notice.expires.addingTimeInterval(-1)) == .init(requests:[notice],recheck:notice.expires))
    #expect(try reader.permissionInventory(now:notice.expires) == .init(requests:[],recheck:nil))
}

@Test("BR-3: malformed or permissive responses release without consuming them", arguments: [true,false])
func permissionMailboxRejectsImproperResponse(_ restrictive: Bool) throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35))
    let request = try #require(try reader.pendingPermissions().first)
    let responses = try f.responseDir(), name = request.id.uuidString + ".json"
    let data: Data
    if restrictive {
        data = Data("{".utf8)
        try responses.put(data,name:name)
    } else {
        try reader.answerPermission(request,decision:.allowOnce)
        let valid = try #require(try responses.read(name))
        data = valid.data
        try responses.put(data,name:name,existing:valid,mode:0o644)
    }
    #expect(f.box.poll(pending) == .released)
    #expect(try responses.read(name,privateMode:false)?.data == data)
    withExtendedLifetime(reader) {}
}

@Test("ISL-23: callback and permit deadlines can only shorten the published review window")
func permissionMailboxCapsAbsoluteReviewDeadline() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let start = ContinuousClock.now, wall = Date.now
    for (cap, expected) in [(25,25), (125,120)] {
        let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:120,hookSeconds:135,
                                                  latestDeadline:start + .seconds(cap),now:wall,instant:start))
        #expect(pending.deadline == start + .seconds(expected))
        #expect(pending.request.expires == wall.addingTimeInterval(Double(expected)))
        let published = try #require(try reader.pendingPermissions().first)
        #expect(published.id == pending.request.id)
        try reader.answerPermission(published,decision:.allowOnce)
        #expect(f.box.poll(pending,now:wall,instant:pending.deadline) == .released)
        try f.box.discard(pending)
    }
    #expect(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:45,
                          latestDeadline:start,now:wall,instant:start) == nil)
    #expect(try reader.pendingPermissions().isEmpty)
}

@Test("BR-3: the scoped reader cannot reply into a replacement directory")
func permissionReaderPinsItsMailbox() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35))
    let request = try #require(try reader.pendingPermissions().first)
    let replies = f.root.appendingPathComponent("responses")
    let held = f.root.appendingPathComponent("held-responses")
    try FileManager.default.moveItem(at:replies,to:held)
    try FileManager.default.createDirectory(at:replies,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    #expect(throws: BridgeFailure.changed) { try reader.answerPermission(request,decision:.allowOnce) }
    #expect(try FileManager.default.contentsOfDirectory(atPath:replies.path).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath:held.path).isEmpty)
    #expect(f.box.poll(pending) == .released)
}

@Test("BR-3: a matching reply and fresh heartbeat file do not survive reader death")
func permissionMailboxRejectsAHeartbeatWithoutItsLease() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let root = try BridgeDirectory.anchor(f.root,privateMode:true)
    var reader: IslandSpool.Reader? = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35))
    let request = try #require(try reader?.pendingPermissions().first)
    try reader?.answerPermission(request,decision:.allowOnce)
    let previousHeartbeat = try #require(try root.read("heartbeat")).data
    reader = nil
    // A crash leaves the previous heartbeat on disk. A newly started
    // ordinary reader can hold the global lock before publishing its own.
    let nextReader = try f.readerSpool.acquireReader()
    let newHeartbeat = try #require(try root.read("heartbeat"))
    try root.put(previousHeartbeat,name:"heartbeat",existing:newHeartbeat)
    // A concurrent shared observer of the dead owner's inode is not
    // evidence of an exclusive reader, even while the heartbeat is fresh.
    let lease = "permission-reader-" + request.heartbeatOwner.uuidString + ".lock"
    let observer = openat(root.fd,lease,O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    try #require(observer >= 0)
    defer { close(observer) }
    try #require(flock(observer,LOCK_SH | LOCK_NB) == 0)
    #expect(f.box.poll(pending) == .released)
    #expect(try f.responseDir().read(request.id.uuidString + ".json") != nil)
    #expect(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35) == nil)
    withExtendedLifetime(nextReader) {}
}

@Test("BR-3: discarding a pending request is terminal even if its file returns")
func permissionMailboxCannotReviveADiscardedRequest() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35))
    let request = try #require(try reader.pendingPermissions().first)
    let requests = try BridgeDirectory.anchor(f.root).child("requests",privateMode:true)
    let name = request.id.uuidString + ".json"
    let contents = try #require(try requests.read(name)).data
    try reader.answerPermission(request,decision:.allowOnce)
    try f.box.discard(pending)
    try requests.put(contents,name:name)
    #expect(f.box.poll(pending) == .released)
    #expect(try f.responseDir().read(name) != nil)
    withExtendedLifetime(reader) {}
}

@Test("BR-3: question replies cannot authorize Write or contain a partial draft")
func permissionMailboxKeepsQuestionAndWriteSeparate() throws {
    let fixture = try PermissionFixture(); defer { fixture.cleanup() }
    let reader = try fixture.readerSpool.acquirePermissionReader()
    let question = try #require(try fixture.box.open(sessionID:"question",islandSeconds:30,hookSeconds:35,kind:.questionFixture))
    let write = try #require(try fixture.box.open(sessionID:"write",islandSeconds:30,hookSeconds:35))
    let selections: [IslandQuestionFixture.Selection] = [.init(optionIndexes:[1]), .init(optionIndexes:[0,1]),
                                                         .init(optionIndexes:[],other:IslandQuestionFixture.other)]
    let listed = try reader.pendingPermissions()
    #expect(listed.count == 2)
    let questionRequest = try #require(listed.first { $0.id == question.request.id })
    let writeRequest = try #require(listed.first { $0.id == write.request.id })
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerPermission(questionRequest,decision:.allowOnce) }
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerPermission(writeRequest,decision:.answerQuestion(selections)) }
    #expect(throws: BridgeFailure.badConfiguration) {
        try reader.answerPermission(questionRequest,decision:.answerQuestion(Array(selections.dropLast())))
    }
    #expect(fixture.box.poll(question) == .waiting)
    #expect(fixture.box.poll(write) == .waiting)
    try reader.answerPermission(questionRequest,decision:.answerQuestion(selections))
    #expect(fixture.box.poll(question) == .decided(.answerQuestion(selections)))
    #expect(fixture.box.poll(question) == .released)
    #expect(fixture.box.poll(write) == .waiting)
}

@Test("BR-3: a forged Write allow copied onto a question still releases")
func permissionMailboxRejectsAReplyOfTheWrongKind() throws {
    let fixture = try PermissionFixture(); defer { fixture.cleanup() }
    let reader = try fixture.readerSpool.acquirePermissionReader()
    let question = try #require(try fixture.box.open(sessionID:"question",islandSeconds:30,hookSeconds:35,kind:.questionFixture))
    let write = try #require(try fixture.box.open(sessionID:"write",islandSeconds:30,hookSeconds:35))
    let writeRequest = try #require(try reader.pendingPermissions().first { $0.id == write.request.id })
    try reader.answerPermission(writeRequest,decision:.allowOnce)
    let replies = try fixture.responseDir()
    let old = try #require(try replies.read(write.request.id.uuidString + ".json"))
    var forged = try #require(try JSONSerialization.jsonObject(with:old.data) as? [String:Any])
    forged["v"] = question.request.v
    forged["requestID"] = question.request.id.uuidString
    try replies.put(JSONSerialization.data(withJSONObject:forged),name:question.request.id.uuidString + ".json")
    #expect(fixture.box.poll(question) == .released)
    #expect(fixture.box.poll(write) == .decided(.allowOnce))
}

@Test("BR-3: plan choices cannot implicitly approve Write or use arbitrary feedback")
func permissionMailboxKeepsPlanDecisionsScoped() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let plan = try #require(try f.box.open(sessionID:"plan",islandSeconds:30,hookSeconds:35,kind:.planFixture))
    let write = try #require(try f.box.open(sessionID:"write",islandSeconds:30,hookSeconds:35))
    let listed = try reader.pendingPermissions()
    let planRequest = try #require(listed.first { $0.id == plan.request.id })
    let writeRequest = try #require(listed.first { $0.id == write.request.id })
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerPermission(planRequest,decision:.allowOnce) }
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerPermission(planRequest,decision:.planFeedback("unqualified")) }
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerPermission(writeRequest,decision:.approvePlan(.auto)) }
    #expect(f.box.poll(plan) == .waiting)
    try reader.answerPermission(planRequest,decision:.approvePlan(.manual))
    #expect(f.box.poll(plan) == .decided(.approvePlan(.manual)))
    #expect(f.box.poll(plan) == .released)
    #expect(f.box.poll(write) == .waiting)
}

@Test("BR-3: a missing or unverified plan mode cannot leave plan mode", arguments: [nil, "acceptEdits", "bypassPermissions"] as [String?])
func permissionMailboxRejectsUnsupportedPlanMode(_ mode: String?) throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"plan",islandSeconds:30,hookSeconds:35,kind:.planFixture))
    let request = try #require(try reader.pendingPermissions().first)
    var reply: [String:Any] = ["v":request.v,"requestID":request.id.uuidString,
                               "heartbeatOwner":request.heartbeatOwner.uuidString,"action":"approvePlan"]
    if let mode { reply["mode"] = mode }
    try f.responseDir().put(JSONSerialization.data(withJSONObject:reply),name:request.id.uuidString + ".json")
    #expect(f.box.poll(pending) == .released)
}

@Test("BR-3: delayed publication of an earlier request invalidates the displayed head")
func permissionMailboxRechecksTheOldestBeforeSending() async throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let earlier = Date()
    try await Task.sleep(for:.milliseconds(10))
    let write = try #require(try f.box.open(sessionID:"displayed",islandSeconds:30,hookSeconds:35))
    let displayed = try #require(try reader.pendingPermissions().first)
    let plan = try #require(try f.box.open(sessionID:"earlier",islandSeconds:30,hookSeconds:35,kind:.planFixture,now:earlier))
    #expect(try reader.pendingPermissions().count == 2)
    #expect(throws: BridgeFailure.changed) { try reader.answerOldestPermission(displayed,decision:.allowOnce) }
    #expect(f.box.poll(write) == .waiting)
    #expect(f.box.poll(plan) == .waiting)
    #expect(try f.responseDir().names().isEmpty)
    try f.box.discard(plan)
    try reader.answerOldestPermission(displayed,decision:.allowOnce)
    #expect(f.box.poll(write) == .decided(.allowOnce))
}

@Test("BR-3: a held publication lock cannot admit another publisher or a head decision")
func permissionMailboxFailsClosedWhenQueueIsBusy() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"head",islandSeconds:30,hookSeconds:35))
    let head = try #require(try reader.pendingPermissions().first)
    let root = try BridgeDirectory.anchor(f.root,privateMode:true)
    let lock = try root.lock(IslandPermissionMailbox.queueLockName)
    defer { withExtendedLifetime(lock) {} }
    #expect(throws: BridgeFailure.changed) { try f.box.open(sessionID:"next",islandSeconds:30,hookSeconds:35) }
    #expect(throws: BridgeFailure.changed) { try reader.answerOldestPermission(head,decision:.allowOnce) }
    #expect(f.box.poll(pending) == .waiting)
    #expect(try f.responseDir().names().isEmpty)
}

@Test("BR-3: an over-limit mailbox cannot prove a displayed request is first")
func permissionMailboxRejectsAPartialHeadInventory() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"displayed",islandSeconds:30,hookSeconds:35))
    let displayed = try #require(try reader.pendingPermissions().first)
    let requests = try BridgeDirectory.anchor(f.root).child("requests",privateMode:true)
    for index in 0..<128 { try requests.put(Data([0]),name:"extra-\(index)") }
    #expect(throws: BridgeFailure.tooLarge) { try reader.answerOldestPermission(displayed,decision:.allowOnce) }
    #expect(f.box.poll(pending) == .waiting)
    #expect(try f.responseDir().names().isEmpty)
}

@Test("BR-3: the bridge's own temporary files do not fill the 128-entry inventory")
func permissionMailboxIgnoresItsTemporaryFilesInTheInventoryLimit() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"displayed",islandSeconds:30,hookSeconds:35))
    let requests = try BridgeDirectory.anchor(f.root).child("requests",privateMode:true)
    // Writers killed before their rename leave these behind.
    for _ in 0..<200 { try requests.put(Data([0]),name:".adb-\(UUID().uuidString).tmp") }
    try reader.pulse()  // Keep the heartbeat live however long the writes took.
    let displayed = try #require(try reader.pendingPermissions().first)
    try reader.answerOldestPermission(displayed,decision:.allowOnce)
    #expect(f.box.poll(pending) == .decided(.allowOnce))
    // A folder too large to list whole still proves nothing.
    for _ in 0..<824 { try requests.put(Data([0]),name:".adb-\(UUID().uuidString).tmp") }
    try reader.pulse()
    #expect(throws: BridgeFailure.tooLarge) { try reader.pendingPermissions() }
}

@Test("BR-3, SEC-7: pruning removes only day-old temporary files, from all four permission folders")
func spoolPruneRemovesStaleTemporaryFilesFromPermissionFolders() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquirePermissionReader()
    let pending = try #require(try f.box.open(sessionID:"kept",islandSeconds:30,hookSeconds:35))
    for area in ["respond-invocations","codex-notices"] {
        try FileManager.default.createDirectory(at:f.root.appendingPathComponent(area),withIntermediateDirectories:false,
                                                attributes:[.posixPermissions:0o700])
    }
    let base = try BridgeDirectory.anchor(f.root)
    let requests = try base.child("requests",privateMode:true)
    func age(_ relative: String) throws {
        let day = timespec(tv_sec:time(nil) - 2 * 86_400,tv_nsec:0)
        #expect(utimensat(AT_FDCWD,f.root.appendingPathComponent(relative).path,[day,day],AT_SYMLINK_NOFOLLOW) == 0)
    }
    func temporaryName() -> String { ".adb-\(UUID().uuidString).tmp" }
    var staleTemps: [String:String] = [:], freshTemps: [String:String] = [:]
    for area in RespondRetention.Area.allCases.map(\.rawValue) {
        let dir = try base.child(area,privateMode:true)
        staleTemps[area] = temporaryName(); freshTemps[area] = temporaryName()
        try dir.put(Data([0]),name:staleTemps[area]!); try dir.put(Data([0]),name:freshTemps[area]!)
        try age(area + "/" + staleTemps[area]!)
    }
    let stale = staleTemps["requests"]!, fresh = freshTemps["requests"]!
    // Named like an event, which the events folder would prune, but not the bridge's here.
    let eventLike = "0000000000000001-\(UUID().uuidString).json"
    for name in ["extra-old",eventLike] { try requests.put(Data([0]),name:name) }
    for name in [stale,"extra-old",eventLike,pending.request.id.uuidString + ".json"] { try age("requests/" + name) }
    // Day-old names that are not the bridge's own regular temporary files stay.
    let retiring = ".adb-retiring-\(UUID().uuidString)-\(UUID().uuidString).json"
    let linked = temporaryName(), linkedTo = temporaryName(), folder = temporaryName(), symlink = temporaryName()
    try requests.put(Data([0]),name:retiring)
    try requests.put(Data([0]),name:linked)
    #expect(link(f.root.appendingPathComponent("requests/" + linked).path,
                 f.root.appendingPathComponent("requests/" + linkedTo).path) == 0)
    try FileManager.default.createDirectory(at:f.root.appendingPathComponent("requests/" + folder),withIntermediateDirectories:false)
    #expect(symlinkat("/nonexistent-synthetic-target",requests.fd,symlink) == 0)
    for name in [retiring,linked,folder,symlink] { try age("requests/" + name) }
    try reader.prune()
    let names = Set(try requests.names())
    #expect(!names.contains(stale) && names.isSuperset(of:[fresh,"extra-old",eventLike]))
    for (kind,name) in [("retiring copy",retiring),("hard link",linked),("hard link",linkedTo),("folder",folder),("symlink",symlink)] {
        #expect(names.contains(name),"day-old \(kind) removed")
    }
    for area in staleTemps.keys {
        let left = Set(try base.child(area,privateMode:true).names())
        #expect(!left.contains(staleTemps[area]!),"stale temporary file kept in \(area)")
        #expect(left.contains(freshTemps[area]!),"fresh temporary file removed from \(area)")
    }
    #expect(try reader.pendingPermissions().map(\.id) == [pending.request.id])
}

@Test("SEC-9: the Write lane needs an opted-in owner and publishes validated display data only")
func respondWriteNeedsItsOwnOwnerAndRedactsBeforePublication() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let mailbox = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    do {
        let fixtureReader = try f.readerSpool.acquirePermissionReader()
        #expect(try mailbox.currentRespondOwner() == nil)
        withExtendedLifetime(fixtureReader) {}
    }
    let reader = try f.readerSpool.acquireRespondReader()
    let owner = try #require(try mailbox.currentRespondOwner())
    let preview = try #require(RespondWritePreview(target:"/example/start.txt",directory:"/example/project",
                                                contents:"API_TOKEN=synthetic-secret\npublic=kept"))
    #expect(try mailbox.open(sessionID:"s",islandSeconds:30,hookSeconds:35,kind:.respondWrite,
                            writePreview:preview,expectedOwner:UUID()) == nil)
    let pending = try #require(try mailbox.open(sessionID:"s",islandSeconds:30,hookSeconds:35,kind:.respondWrite,
                                               writePreview:preview,expectedOwner:owner))
    let request = try #require(try reader.pendingPermissions().first)
    let bytes = try #require(try BridgeDirectory.anchor(f.root).child("requests").read(request.id.uuidString+".json")).data
    let disk = String(decoding:bytes,as:UTF8.self)
    #expect(!disk.contains("synthetic-secret"))
    #expect(disk.contains("public=kept"))
    #expect(mailbox.poll(pending) == .waiting)
    try reader.answerOldestPermission(request,decision:.allowOnce)
    #expect(mailbox.poll(pending) == .decided(.allowOnce))
}

@Test("SEC-9: a clipped Write preview cannot be approved from the panel")
func respondWriteRefusesApprovalForAnIncompletePreview() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireRespondReader()
    let mailbox = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    let owner = try #require(try mailbox.currentRespondOwner())
    let preview = try #require(RespondWritePreview(target:"/example/start.txt",directory:nil,contents:String(repeating:"a",count:2048)))
    #expect(preview.truncated)
    let pending = try #require(try mailbox.open(sessionID:"s",islandSeconds:30,hookSeconds:35,kind:.respondWrite,
                                               writePreview:preview,expectedOwner:owner))
    let request = try #require(try reader.pendingPermissions().first)
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(request,decision:.allowOnce) }
    try reader.answerOldestPermission(request,decision:.release)
    #expect(mailbox.poll(pending) == .released)
}

@Test("Codex notices cannot accept or consume an approval decision")
func codexNoticeIsOnlyAReaderHint() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireCodexShellReader()
    let codex = try IslandPermissionMailbox(directory:f.root,lane:.codexShell)
    let claude = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    let owner = try #require(try codex.currentRespondOwner())
    let process = try #require(BridgeProcessIdentity.running(getpid()))
    #expect(try claude.currentRespondOwner() == nil)
    let notice = try #require(try codex.open(sessionID:"fixture",islandSeconds:6,hookSeconds:11,kind:.codexShellNotice,
                                           expectedOwner:owner,sourceProcess:process))
    let record = try #require(try reader.pendingPermissions().first)
    let file = try #require(try BridgeDirectory.anchor(f.root).child("codex-notices").read("notice.json"))
    let object = try #require(try JSONSerialization.jsonObject(with:file.data) as? [String:Any])
    #expect(Set(object.keys) == ["v","id","heartbeatOwner","sessionID","issued","expires","sourceProcess"])
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(record,decision:.allowOnce) }
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(record,decision:.deny(nil)) }
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(record,decision:.release) }
    #expect(try f.responseDir().names().isEmpty)
    #expect(codex.poll(notice,instant:notice.deadline) == .released)
}

@Test("Repeated Codex notices replace one owned slot and never accumulate in Claude's queue")
func codexNoticesStayOutOfClaudeInventory() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let process = try #require(BridgeProcessIdentity.running(getpid()))
    let root = try BridgeDirectory.anchor(f.root,privateMode:true)
    do {
        let reader = try f.readerSpool.acquireCodexShellReader()
        let codex = try IslandPermissionMailbox(directory:f.root,lane:.codexShell)
        let owner = try #require(try codex.currentRespondOwner())
        var newest: UUID?
        for _ in 0..<130 {
            newest = try #require(try codex.open(sessionID:"fixture",islandSeconds:6,hookSeconds:11,kind:.codexShellNotice,
                                                expectedOwner:owner,sourceProcess:process)).request.id
        }
        #expect(try reader.pendingPermissions().map(\.id) == [newest].compactMap { $0 })
        let slot = try root.child("codex-notices")
        #expect(try slot.names() == ["notice.json"])
        #expect(try root.child("requests").names().isEmpty)
        let owned = try #require(try slot.read("notice.json"))
        let slotPath = f.root.appendingPathComponent("codex-notices/notice.json").path
        #expect(removexattr(slotPath,RespondRetention.attribute,0) == 0)
        #expect(try codex.open(sessionID:"fixture",islandSeconds:6,hookSeconds:11,kind:.codexShellNotice,
                               expectedOwner:owner,sourceProcess:process) == nil)
        #expect(try slot.read("notice.json")?.identity == owned.identity)
        #expect(try slot.read("notice.json")?.data == owned.data)
        let unowned = Data("a user file the bridge must not replace".utf8)
        try slot.put(unowned,name:"notice.json",existing:owned)
        #expect(try codex.open(sessionID:"fixture",islandSeconds:6,hookSeconds:11,kind:.codexShellNotice,
                               expectedOwner:owner,sourceProcess:process) == nil)
        #expect(try slot.read("notice.json")?.data == unowned)
    }
    let claude = try f.readerSpool.acquireRespondReader()
    #expect(try claude.pendingPermissions().isEmpty)
}

@Test("ISL-20: explicit Write denial masks the reason before publication and cannot allow Write")
func respondWriteProtectsItsDenialReason() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireRespondReader()
    let mailbox = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    let owner = try #require(try mailbox.currentRespondOwner())
    let preview = try #require(RespondWritePreview(target:"/example/start.txt",directory:nil,contents:"proposed"))
    let waiting = try #require(try mailbox.open(sessionID:"fixture",islandSeconds:30,hookSeconds:45,
                                               kind:.respondWrite,writePreview:preview,expectedOwner:owner))
    let request = try #require(try reader.pendingPermissions().first)
    for reason in ["  ", "Try a\nsecond line", "Invisible\u{202E}text", String(repeating:"界",count:342),
                   String(repeating:"a",count:1010) + " Cookie: x"] {
        #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(request,decision:.deny(reason)) }
    }
    #expect(try f.responseDir().names().isEmpty)
    #expect(mailbox.poll(waiting) == .waiting)
    let reason = "改用测试文件。 Authorization: Bearer synthetic-only"
    try reader.answerOldestPermission(request,decision:.deny(reason))
    let published = try #require(try f.responseDir().read(request.id.uuidString + ".json")).data
    let reply = try #require(try JSONSerialization.jsonObject(with:published) as? [String:Any])
    #expect(reply["action"] as? String == "deny")
    #expect(reply["reason"] as? String == "改用测试文件。 Authorization: ••••••")
    #expect(!String(decoding:published,as:UTF8.self).contains("synthetic-only"))
    #expect(mailbox.poll(waiting) == .decided(.deny("改用测试文件。 Authorization: ••••••")))
}

@Test("SEC-9: ambiguous Write paths and hidden control bytes must be reviewed in terminal")
func respondWriteDoesNotApproveAlteredDisplayBytes() throws {
    let path = try #require(RespondWritePreview(target:"/example/two  spaces.txt",directory:nil,contents:"hello"))
    let other = try #require(RespondWritePreview(target:"/example/two spaces.txt",directory:nil,contents:"hello"))
    #expect(path.target == other.target)
    #expect(path.truncated)
    #expect(!other.truncated)
    let hidden = try #require(RespondWritePreview(target:"/example/start.txt",directory:nil,contents:"a\u{0007}bc"))
    #expect(hidden.contents == "abc")
    #expect(hidden.truncated)
    let masked = try #require(RespondWritePreview(target:"/example/start.txt",directory:nil,contents:"API_TOKEN=synthetic-secret"))
    #expect(masked.contents == "API_TOKEN=••••••")
    #expect(!masked.truncated)
}

@Test("SEC-9: JSON expansion cannot publish a Write request the reader cannot consume")
func permissionMailboxRejectsOversizeEncodedPreview() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireRespondReader()
    let mailbox = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    let owner = try #require(try mailbox.currentRespondOwner())
    let quotes = String(repeating:"\"",count:1400)
    let target = "/" + String(repeating:"\"",count:510)
    let directory = "/" + String(repeating:"\"",count:120)
    let preview = try #require(RespondWritePreview(target:target,directory:directory,contents:quotes))
    #expect(preview.contents == quotes)
    #expect(throws: BridgeFailure.tooLarge) {
        _ = try mailbox.open(sessionID:"fixture",islandSeconds:30,hookSeconds:75,kind:.respondWrite,
                             writePreview:preview,expectedOwner:owner)
    }
    #expect(try reader.pendingPermissions().isEmpty)
    #expect(try BridgeDirectory.anchor(f.root).child("requests").names().isEmpty)
}

@Test("SEC-9: a packaged questionnaire requires a matching explicit question answer")
func permissionMailboxKeepsQuestionAndWriteDecisionsSeparate() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireRespondReader()
    let box = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    let owner = try #require(try box.currentRespondOwner())
    let preview = RespondQuestionPreview(questions:[.init(prompt:"Which command is clearer?",multiple:false,options:[
        .init(label:"First",description:"Useful for testing."),.init(label:"Second",description:"Also a fixture.")
    ])])
    #expect(try box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:75,kind:.respondQuestion,questionPreview:preview) == nil)
    let pending = try #require(try box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:75,kind:.respondQuestion,
                                          questionPreview:preview,expectedOwner:owner))
    let request = try #require(try reader.pendingPermissions().first)
    #expect(request.id == pending.request.id && request.heartbeatOwner == owner)
    #expect(request.kind == .respondQuestion && request.sessionID == "fixture" && request.questionPreview == preview)
    #expect(box.poll(pending) == .waiting)
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(request,decision:.allowOnce) }
    #expect(throws: BridgeFailure.badConfiguration) {
        try reader.answerOldestPermission(request,decision:.answerQuestion([.init(optionIndexes:[1,0])]))
    }
    #expect(box.poll(pending) == .waiting)
    let explicit = BridgePermissionDecision.answerQuestion([.init(optionIndexes:[1])])
    try reader.answerOldestPermission(request,decision:explicit)
    #expect(box.poll(pending) == .decided(explicit))
    #expect(box.poll(pending) == .released)
}

@Test("SEC-9: ordinary plan responses cannot send Auto or authorize Write")
func permissionMailboxKeepsOrdinaryPlanManual() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireRespondReader()
    let box = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    let owner = try #require(try box.currentRespondOwner())
    let preview = try #require(RespondPlanPreview(protecting:"# Review\n\nRead the current plan.\n"))
    let pending = try #require(try box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:75,kind:.respondPlan,
                                          planPreview:preview,expectedOwner:owner))
    let request = try #require(try reader.pendingPermissions().first)
    #expect(request.kind == .respondPlan && request.planPreview == preview)
    #expect(box.poll(pending) == .waiting)
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(request,decision:.allowOnce) }
    #expect(throws: BridgeFailure.badConfiguration) { try reader.answerOldestPermission(request,decision:.approvePlan(.auto)) }
    #expect(throws: BridgeFailure.badConfiguration) {
        try reader.answerOldestPermission(request,decision:.planFeedback("Authorization: Bearer synthetic-only"))
    }
    #expect(box.poll(pending) == .waiting)
    try reader.answerOldestPermission(request,decision:.approvePlan(.manual))
    #expect(box.poll(pending) == .decided(.approvePlan(.manual)))
    #expect(box.poll(pending) == .released)
}

@Test("ISL-55: only a scoped Respond request can carry CLI identity for waiting Jump")
func pendingRequestsPreserveSourceIdentityWithoutGrantingAReply() throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let source = BridgeProcessIdentity(pid:123,startedAtMicros:1000)
    do {
        let reader = try f.readerSpool.acquirePermissionReader()
        #expect(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:75,sourceProcess:source) == nil)
        #expect(try reader.pendingPermissions().isEmpty)
    }

    let reader = try f.readerSpool.acquireRespondReader()
    let box = try IslandPermissionMailbox(directory:f.root,lane:.respond)
    let owner = try #require(try box.currentRespondOwner())
    let preview = try #require(RespondWritePreview(target:"/private/tmp/synthetic-waiting.txt",directory:nil,contents:"fixture"))
    let pending = try #require(try box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:75,kind:.respondWrite,
        writePreview:preview,expectedOwner:owner,sourceProcess:source))
    let request = try #require(try reader.pendingPermissions().first)
    #expect(request.sourceProcess == source)
    #expect(box.poll(pending) == .waiting)
    let original = try BridgeJSON.encode(request)
    var wire = try #require(try JSONSerialization.jsonObject(with:original) as? [String:Any])
    wire.removeValue(forKey:"sourceProcess")
    let previous = try BridgeJSON.decode(BridgePermissionRequest.self,JSONSerialization.data(withJSONObject:wire))
    #expect(previous.sourceProcess == nil && previous.id == request.id)
    #expect(try f.responseDir().names().isEmpty)
}
