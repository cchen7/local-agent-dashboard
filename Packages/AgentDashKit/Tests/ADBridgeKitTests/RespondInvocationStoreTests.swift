import ADBridgeKit
import Foundation
import Testing

@Test("SEC-9: a callback cannot create its own launch permit directory")
func missingLaunchPermitDirectoryRemainsMissing() throws {
    let root = URL(fileURLWithPath:"/private/tmp",isDirectory:true)
        .appendingPathComponent("adb-invocation-test-"+UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer { try? FileManager.default.removeItem(at:root) }
    #expect(throws: BridgeFailure.absent) { try RespondInvocationStore(root:root) }
    #expect(try FileManager.default.contentsOfDirectory(atPath:root.path).isEmpty)
}
