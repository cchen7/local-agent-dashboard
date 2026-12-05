@testable import ADBridgeKit
import Darwin
import Foundation
import Testing

@Test("SEC-9: valid signatures on unrelated files or processes do not identify the pinned CLI")
func respondClientIdentityRejectsUnrelatedSignatures() throws {
    let selfIdentity = try #require(BridgeProcessIdentity.running(getpid()))
    #expect(!RespondClientIdentity.matchesExecutable(URL(fileURLWithPath:"/usr/bin/true")))
    #expect(!RespondClientIdentity.matchesRunningProcess(selfIdentity))
}
