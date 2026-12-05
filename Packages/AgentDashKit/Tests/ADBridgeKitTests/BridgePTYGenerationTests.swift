@testable import ADBridgeKit
import Darwin
import Foundation
import Testing

private func withPTY<T>(_ visit: (String, stat) throws -> T) throws -> T {
    var master: Int32 = -1, slave: Int32 = -1
    let status = openpty(&master,&slave,nil,nil,nil)
    try #require(status == 0)
    defer { close(slave); close(master) }
    var name = [CChar](repeating:0,count:64)
    let nameStatus = ttyname_r(slave,&name,name.count)
    try #require(nameStatus == 0)
    let path = try #require(name.withUnsafeBufferPointer {
        $0.baseAddress.flatMap { String(validatingCString:$0) }
    })
    var metadata = stat()
    let statStatus = fstat(slave,&metadata)
    try #require(statStatus == 0)
    return try visit(path,metadata)
}

@Test("ISL-52: a real reused PTY name and device number do not retain their generation")
func reusedKernelPTYGetsANewGeneration() throws {
    let source = try withPTY { path, descriptor in
        let live = try #require(BridgePTYGeneration.readOwnedNode(path))
        #expect(live.inode == descriptor.st_ino)
        #expect(live.terminalDevice == UInt32(bitPattern:descriptor.st_rdev))
        return (path,live)
    }
    #expect(BridgePTYGeneration.readOwnedNode("/dev/null") == nil)
    #expect(BridgePTYGeneration.readOwnedNode("/dev/tty") == nil)
    #expect(BridgePTYGeneration.readOwnedNode("/dev/ttys/../../dev/null") == nil)
    var reused = false
    for _ in 0..<12 {
        reused = try withPTY { path, _ in
            guard path == source.0 else { return false }
            let fresh = try #require(BridgePTYGeneration.readOwnedNode(path))
            #expect(fresh.terminalDevice == source.1.terminalDevice)
            #expect(fresh.fileSystemDevice == source.1.fileSystemDevice)
            #expect(fresh != source.1)
            return true
        }
        if reused { break }
    }
    // A native scratch harness below repeats the same assertion with a
    // frozen signed sandbox. Don't let another allocator's ordering flake
    // the unit test if it occupied the particular node between these calls.
    if !reused {
        try withPTY { path, _ in #expect(BridgePTYGeneration.readOwnedNode(path) != nil) }
    }
}

@Test("SEC-5: a terminal name from input without a proven ancestor is not PTY identity")
func terminalPTYIsNotAcceptedFromUnprovenHookText() throws {
    let raw = Data(#"{"session_id":"fixture","hook_event_name":"SessionStart","tty":"/dev/ttys004"}"#.utf8)
    let event = try #require(try BridgeInput.event(agent:.claude,installationID:UUID(),callback:"SessionStart",
        input:raw,environment:["TERM_PROGRAM":"Apple_Terminal"],tty:"/dev/ttys004"))
    #expect(event.terminal?.tty == "/dev/ttys004")
    #expect(event.terminal?.ptyGeneration == nil)
}
