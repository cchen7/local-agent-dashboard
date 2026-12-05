@testable import ADBridgeKit
import Foundation
import Testing

@Test("Codex notices only recognize the qualified native shell envelope")
func codexShellRequestRejectsOtherApprovals() throws {
    let session = UUID(), turn = UUID()
    let input: [String:Any] = [
        "hook_event_name":"PermissionRequest","tool_name":"Bash","permission_mode":"default",
        "session_id":session.uuidString.lowercased(),"turn_id":turn.uuidString.lowercased(),
        "cwd":"/private/tmp/synthetic workspace",
        "tool_input":["command":"printf '%s' sample","description":"Write the fixture marker"]
    ]
    let accepted = try #require(CodexShellNoticeInput(input))
    #expect(accepted.session == session && accepted.turn == turn)
    #expect(accepted.workspace == "/private/tmp/synthetic workspace")
    let variants: [[String:Any]] = [
        ["tool_input":["command":"printf '%s' sample","description":"network-access fixture.invalid"]],
        ["tool_input":["command":"printf '%s' sample","chars":"x"]],
        ["tool_input":["command":false,"description":"Wrong type"]],
        ["agent_id":"synthetic-subagent"],
        ["tool_name":"write_stdin"],
        ["turn_id":"not a canonical turn ID"],
        ["permission_mode":"bypassPermissions"]
    ]
    for fields in variants {
        #expect(CodexShellNoticeInput(input.merging(fields) { _, value in value }) == nil)
    }
}

@Test("A Codex process argument snapshot stops before the environment")
func codexArgumentsIgnoreEnvironmentAndRejectTruncation() {
    let suffix = Array("/fixture/codex\0\0/fixture/codex\0--no-daemon\0TEST=not-an-argument\0".utf8)
    let prefix = withUnsafeBytes(of:Int32(2)) { Array($0) }
    #expect(CodexShellInvocationStore.parseArguments((prefix + suffix)[...]) == ["/fixture/codex","--no-daemon"])
    let short = Array("/fixture/codex\0\0/fixture/codex\0--no-daemon".utf8)
    #expect(CodexShellInvocationStore.parseArguments((prefix + short)[...]) == nil)
}
