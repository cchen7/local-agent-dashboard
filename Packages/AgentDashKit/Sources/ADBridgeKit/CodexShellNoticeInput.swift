import Foundation

/// Keep only identifiers and the workspace used for the in-memory scope check.
package struct CodexShellNoticeInput: Sendable {
    package let session, turn: UUID
    package let workspace: String

    package init?(_ input: [String:Any]) {
        // The pinned CLI also uses Bash for network authorizations, marked
        // with a reserved description. Never interpret those as shell calls.
        // Unknown fields (including subagent context) keep the native prompt.
        let known = Set(["hook_event_name","tool_name","permission_mode","session_id","turn_id","cwd",
                         "tool_input","model","transcript_path"])
        guard Set(input.keys).isSubset(of:known),
              input["hook_event_name"] as? String == "PermissionRequest",
              input["tool_name"] as? String == "Bash", input["permission_mode"] as? String == "default",
              let session = Self.id(input["session_id"]), let turn = Self.id(input["turn_id"]),
              let workspace = input["cwd"] as? String, let tool = input["tool_input"] as? [String:Any],
              Set(tool.keys).isSubset(of:["command","description"]),
              tool["description"] == nil || tool["description"] is NSNull || tool["description"] is String,
              (tool["description"] as? String)?.hasPrefix("network-access ") != true,
              tool["command"] is String
        else { return nil }
        self.session = session
        self.turn = turn
        self.workspace = workspace
    }

    private static func id(_ value: Any?) -> UUID? {
        guard let text = value as? String, let id = UUID(uuidString:text), id.uuidString.lowercased() == text
        else { return nil }
        return id
    }
}
