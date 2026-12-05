@testable import ADBridgeKit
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

@Test("ISL-23: each copied command carries just its selected duration; old commands still omit the flag")
func copiedLaunchKeepsItsOwnDuration() throws {
    let home = URL(fileURLWithPath:"/example/QA's home",isDirectory:true)
    let spool = home.appendingPathComponent(".agent-dashboard/island",isDirectory:true)
    let helpers = URL(fileURLWithPath:"/example/QA.app/Contents/Helpers",isDirectory:true)
    let old = try #require(RespondWriteLaunch.terminalCommand(helpers:helpers,spool:spool,hostHome:home))
    let short = try #require(RespondWriteLaunch.terminalCommand(helpers:helpers,spool:spool,hostHome:home,reviewTimeout:.short))
    let standard = try #require(RespondWriteLaunch.questionCommand(helpers:helpers,spool:spool,hostHome:home,reviewTimeout:.standard))
    let long = try #require(RespondWriteLaunch.planCommand(helpers:helpers,spool:spool,hostHome:home,reviewTimeout:.long))
    #expect(!old.contains("--review-seconds"))
    for (command, tool, seconds) in [(short,"prepare-respond",30), (standard,"prepare-respond-question",60),
                                     (long,"prepare-respond-plan",120)] {
        #expect(command.contains(tool))
        #expect(command.range(of:"--review-seconds") != nil)
        #expect(command.contains("'\"'\"'\(seconds)'\"'\"' && exec "))
    }
}

@Test("SEC-9: timed permits require their own tool and settings binding; legacy permits reject mixed timing")
func timedPermitCannotBecomeALegacyOrDifferentToolPermit() throws {
    let id = UUID()
    var json: [String:Any] = [
        "v":4,"id":id.uuidString,"cliVersion":RespondClientIdentity.claudeVersion,
        "launcher":["pid":2,"startedAtMicros":1],"session":UUID().uuidString,
        "readerOwner":UUID().uuidString,"issued":100,"expires":200,
        "scope":"Write",
        "timing":["timeout":120,"settingsIdentity":["device":1,"inode":2,"born":1,"nanos":0],
                  "settingsDigest":Data(repeating:1,count:32).base64EncodedString()]
    ]
    func recognized() throws -> Bool {
        RespondInvocationStore.recognizesRetention(try JSONSerialization.data(withJSONObject:json),
                                                    name:id.uuidString + ".json")
    }
    #expect(try recognized())
    json["scope"] = nil
    #expect(try !recognized())
    json["v"] = 1
    #expect(try !recognized())
    json["timing"] = nil
    #expect(try recognized())
    json["v"] = 4
    json["scope"] = "AskUserQuestion"
    #expect(try !recognized())
    json["timing"] = ["timeout":90,"settingsIdentity":["device":1,"inode":2,"born":1,"nanos":0],
                      "settingsDigest":Data(repeating:1,count:32).base64EncodedString()] as [String:Any]
    #expect(try !recognized())
}
