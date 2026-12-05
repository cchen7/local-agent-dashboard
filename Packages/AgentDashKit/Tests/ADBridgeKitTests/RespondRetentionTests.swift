@testable import ADBridgeKit
import Darwin
import Foundation
import Testing

private final class RetentionFixture {
    let path: URL
    let root: BridgeDirectory
    let retention = RespondRetention()
    let clock: RespondRetention.Clock

    init() throws {
        path = URL(fileURLWithPath:"/private/tmp/adb-retention-" + UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        root = try BridgeDirectory.anchor(path,privateMode:true)
        clock = try #require(RespondRetention.Clock.current)
    }

    deinit { try? FileManager.default.removeItem(at:path) }

    func directory(_ area: RespondRetention.Area) throws -> BridgeDirectory {
        try root.child(area.rawValue,create:true,privateMode:true)
    }

    func prune(hours: TimeInterval = 25, ticks: UInt64 = 90_000_000_000_000,
               boot: UUID? = nil) -> Int {
        retention.prune(in:root,now:Date.now.addingTimeInterval(hours * 3600),
                        clock:.init(boot:boot ?? clock.boot,tick:clock.tick + ticks)) { try root.checkPath(path.path) }
    }
}

@Test("SEC-7: only unchanged, private Respond publications age out, including an orphan reply")
func respondRetentionKeepsEditsAndUnknownFiles() throws {
    let f = try RetentionFixture()
    let requests = try f.directory(.requests), responses = try f.directory(.responses), invocations = try f.directory(.invocations)
    let id = UUID().uuidString + ".json", edited = UUID().uuidString + ".json"
    let untagged = UUID().uuidString + ".json", copied = UUID().uuidString + ".json"
    let external = UUID().uuidString + ".json", alias = UUID().uuidString + ".json", linked = UUID().uuidString + ".json"
    let stamp = UUID().uuidString, data = Data("owned bytes".utf8)
    try requests.put(data,name:id,retention:.init(.requests))
    try responses.put(data,name:UUID().uuidString + ".json",retention:.init(.responses))
    try invocations.put(data,name:stamp + ".json",retention:.init(.invocations))
    try invocations.put(data,name:stamp + ".settings.json",retention:.init(.invocations))
    try requests.put(data,name:edited,retention:.init(.requests))
    try requests.put(data,name:untagged)
    try requests.put(data,name:external,retention:.init(.requests))
    let folder = f.path.appendingPathComponent("requests")
    let handle = try FileHandle(forWritingTo:folder.appendingPathComponent(edited))
    try handle.write(contentsOf:Data("EDIT".utf8))
    try handle.close()
    // copyfile can copy the stamp but creates a new inode and name.
    try FileManager.default.copyItem(at:folder.appendingPathComponent(id),to:folder.appendingPathComponent(copied))
    try FileManager.default.createSymbolicLink(at:folder.appendingPathComponent(alias),withDestinationURL:folder.appendingPathComponent(untagged))
    try FileManager.default.linkItem(at:folder.appendingPathComponent(external),to:folder.appendingPathComponent(linked))

    #expect(f.prune(hours:23) == 0)
    #expect(f.prune(ticks:1_000_000_000) == 0) // Wall time jumped; elapsed boot time did not.
    #expect(f.prune(boot:UUID()) == 4) // Files from a previous boot still need 24 hours on disk.
    #expect(try responses.names().isEmpty)
    #expect(try invocations.names().isEmpty)
    #expect(Set(try requests.names()) == [edited,untagged,copied,external,alias,linked])
    #expect(try requests.read(edited)?.data == Data("EDITd bytes".utf8))
}

@Test("SEC-7: a live launcher keeps its generated settings even after the retention cutoff")
func respondRetentionPreservesLiveLaunch() throws {
    let f = try RetentionFixture()
    let dir = try f.directory(.invocations), token = UUID().uuidString
    let running = try #require(BridgeProcessIdentity.running(getpid()))
    let reusedPID = BridgeProcessIdentity(pid:running.pid,startedAtMicros:running.startedAtMicros - 1)
    let liveSettings = token + ".settings.json", staleSettings = UUID().uuidString + ".settings.json"
    try dir.put(Data([1]),name:liveSettings,retention:.init(.invocations,launcher:running))
    try dir.put(Data([2]),name:staleSettings,retention:.init(.invocations,launcher:reusedPID))
    #expect(f.prune() == 1)
    #expect(try dir.names() == [liveSettings])
}

@Test("SEC-7: the retention cursor advances through an overfull directory without deleting unknown files")
func respondRetentionMakesBoundedProgress() throws {
    let f = try RetentionFixture(), dir = try f.directory(.requests)
    for _ in 0..<137 { try dir.put(Data([1]),name:UUID().uuidString + ".json",retention:.init(.requests)) }
    try dir.put(Data([2]),name:"leave-me")
    let first = f.prune(), second = f.prune(), third = f.prune()
    #expect((127...128).contains(first))
    #expect(first + second + third == 137)
    #expect(try dir.names() == ["leave-me"])
}

@Test("SEC-7: a busy queue and replaced private directory leave records untouched")
func respondRetentionRejectsBusyQueueAndDirectoryReplacement() throws {
    let f = try RetentionFixture(), dir = try f.directory(.requests)
    let name = UUID().uuidString + ".json", data = Data([9])
    try dir.put(data,name:name,retention:.init(.requests))
    do {
        let lock = try f.root.lock(IslandPermissionMailbox.queueLockName)
        withExtendedLifetime(lock) { #expect(f.prune() == 0) }
    }
    let requests = f.path.appendingPathComponent("requests"), old = f.path.appendingPathComponent("old")
    try FileManager.default.moveItem(at:requests,to:old)
    let replacement = try f.directory(.requests)
    try replacement.put(data,name:name,retention:.init(.requests))
    #expect(f.prune() == 0)
    #expect(try replacement.read(name)?.data == data)
    #expect(try dir.read(name)?.data == data)
}

@Test("SEC-7: replacement during retirement survives, and interrupted owned retirement is retried")
func respondRetentionPreservesConcurrentReplacement() throws {
    let f = try RetentionFixture(), dir = try f.directory(.requests)
    let name = UUID().uuidString + ".json", original = Data([10]), replacement = Data([11])
    let held = ".adb-retiring-" + UUID().uuidString + "-" + name
    try dir.put(original,name:name,retention:.init(.requests))
    let snapshot = try #require(try dir.read(name,limit:4096,readRetention:true))
    var checks = 0
    #expect(throws: BridgeFailure.changed) {
        try dir.retire(name,as:held,previous:snapshot) {
            checks += 1
            if checks == 2 { try dir.put(replacement,name:name,existing:snapshot) }
        }
    }
    #expect(try dir.names() == [name])
    #expect(try dir.read(name)?.data == replacement)

    // Start another owned file so we can exercise the restore collision.
    let collision = UUID().uuidString + ".json"
    try dir.put(original,name:collision,retention:.init(.requests))
    let previous = try #require(try dir.read(collision,limit:4096,readRetention:true))
    let collisionHeld = ".adb-retiring-" + UUID().uuidString + "-" + collision
    checks = 0
    // Reproduce a writer opening the staged inode under an independently
    // held descriptor before its final validation, and occupying the old name.
    #expect(throws: BridgeFailure.changed) {
        try dir.retire(collision,as:collisionHeld,previous:previous) {
            checks += 1
            if checks == 3 {
                try dir.put(replacement,name:collision)
                let file = try FileHandle(forWritingTo:f.path.appendingPathComponent("requests/" + collisionHeld))
                try file.write(contentsOf:Data([99]))
                try file.close()
            }
        }
    }
    #expect(try dir.read(name)?.data == replacement)
    #expect(try dir.read(collision)?.data == replacement)
    #expect(try dir.read(collisionHeld)?.data == Data([99]))
    let recoverable = UUID().uuidString + ".json"
    try dir.put(original,name:recoverable,retention:.init(.requests))
    let interrupted = ".adb-retiring-" + UUID().uuidString + "-" + recoverable
    #expect(renameatx_np(dir.fd,recoverable,dir.fd,interrupted,UInt32(RENAME_EXCL)) == 0)
    #expect(f.prune() == 1)
    #expect(Set(try dir.names()) == [name,collision,collisionHeld])
}
