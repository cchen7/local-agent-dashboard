import ADBridgeKit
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
    let reader = try f.readerSpool.acquireReader()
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
    var reader: IslandSpool.Reader? = try f.readerSpool.acquireReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:60,hookSeconds:7))
    let request = try #require(try reader?.pendingPermissions().first)
    #expect((1.99...2.01).contains(request.expires.timeIntervalSince(request.issued)))
    try reader?.answerPermission(request,decision:.allowOnce)
    reader = nil
    #expect(f.box.poll(pending) == .released)
    let replacement = try f.readerSpool.acquireReader()
    #expect(try replacement.pendingPermissions().isEmpty)
    #expect(throws: BridgeFailure.changed) { try replacement.answerPermission(request,decision:.allowOnce) }
    let current = try #require(try f.box.open(sessionID:"fixture",islandSeconds:60,hookSeconds:7))
    let request2 = try #require(try replacement.pendingPermissions().first)
    try replacement.answerPermission(request2,decision:.allowOnce)
    #expect(f.box.poll(current,instant:current.deadline) == .released)
    #expect(try f.responseDir().read(request2.id.uuidString + ".json") != nil)
}

@Test("BR-3: malformed or permissive responses release without consuming them", arguments: [true,false])
func permissionMailboxRejectsImproperResponse(_ restrictive: Bool) throws {
    let f = try PermissionFixture(); defer { f.cleanup() }
    let reader = try f.readerSpool.acquireReader()
    let pending = try #require(try f.box.open(sessionID:"fixture",islandSeconds:30,hookSeconds:35))
    let request = try #require(try reader.pendingPermissions().first)
    let responses = try f.responseDir(), name = request.id.uuidString + ".json"
    let data = restrictive ? Data("{".utf8) : Data("""
        {"v":1,"requestID":"(request.id)","heartbeatOwner":"(request.heartbeatOwner)","action":"allowOnce"}
        """.utf8)
    try responses.put(data,name:name,mode:restrictive ? 0o600 : 0o644)
    #expect(f.box.poll(pending) == .released)
    #expect(try responses.read(name,privateMode:false)?.data == data)
    withExtendedLifetime(reader) {}
}
