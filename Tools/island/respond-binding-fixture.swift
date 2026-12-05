// Standalone signed launch witness. This tool cannot publish an approval.
import Darwin
import Foundation

@main private enum BindingFixture {
    private static let roles = ["intended","sibling","copied","restarted","wrong-session","expired","replaced"]
    private struct Observation: Encodable {
        let ticket: UUID
        let actual: BridgeProcessIdentity?
        let matchesPreparedProcess, matchesPreparedSession, expired, authorized: Bool
        let unchangedRecheck: Bool?
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let env = ProcessInfo.processInfo.environment
        guard env["AGENTDASH_RESPOND_BINDING_FIXTURE"] == "1", args.count >= 2,
              let role = env["AGENTDASH_RESPOND_BINDING_ROLE"], roles.contains(role),
              args[1].hasPrefix("/private/tmp/") else { return }
        let fixture = URL(fileURLWithPath:args[1],isDirectory:true)
        let prefix = "AgentDashboard-IslandQA-", leaf = fixture.lastPathComponent
        guard fixture.deletingLastPathComponent().path == "/private/tmp", leaf.hasPrefix(prefix),
              UUID(uuidString:String(leaf.dropFirst(prefix.count))) != nil else { return }
        do {
            let root = try BridgeDirectory.anchor(fixture,privateMode:true)
            if args[0] == "prepare" {
                guard args.count == 5, ["intended","wrong-session","expired","replaced"].contains(role),
                      args[2].hasPrefix("/"), let session = UUID(uuidString:args[3]), let seconds = Int(args[4])
                else { exit(2) }
                try prepare(fixture:fixture,root:root,role:role,executable:URL(fileURLWithPath:args[2]),
                            session:session,seconds:seconds)
            } else if args[0] == "observe", args.count == 3, let ticket = UUID(uuidString:args[2]) {
                try observe(fixture:fixture,root:root,role:role,ticket:ticket)
            }
        } catch {
            if args[0] == "prepare" {
                FileHandle.standardError.write(Data("fixture launch preparation failed\n".utf8))
                exit(2)
            }
        }
    }

    private static func prepare(fixture: URL, root: BridgeDirectory, role: String,
                                executable: URL, session: UUID, seconds: Int) throws {
        let witness = CommandLine.arguments[0]
        guard witness.hasPrefix(fixture.appendingPathComponent("home").path + "/") else { throw BridgeFailure.unowned }
        let store = try RespondInvocationStore(root:fixture,preparing:true)
        let permit = try store.prepare(executable:executable,session:session,lifetimeSeconds:seconds)
        // The fixture uses an executable path with spaces and a single quote.
        // Shell syntax is fixed: each literal word is independently quoted.
        let command = "exec " + [witness,"observe",fixture.path,permit.id.uuidString].map(shellQuote).joined(separator:" ")
        let settings = ["hooks":["PermissionRequest":[["matcher":"Write","hooks":[
            ["type":"command","command":command,"timeout":12]
        ]]]]] as [String:Any]
        try root.put(JSONSerialization.data(withJSONObject:settings,options:.sortedKeys),name:role+"-settings.json")
        try root.put(BridgeJSON.encode(permit),name:role+"-prepared.json")
    }

    private static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of:"'",with:"'\"'\"'") + "'"
    }

    private static func observe(fixture: URL, root: BridgeDirectory, role: String, ticket: UUID) throws {
        guard let input = readBounded(), let object = try JSONSerialization.jsonObject(with:input) as? [String:Any],
              object["hook_event_name"] as? String == "PermissionRequest",
              object["permission_mode"] as? String == "default", object["tool_name"] as? String == "Write",
              let session = object["session_id"] as? String,
              let expected = try root.read(role+"-session",limit:64),
              expected.data == Data(session.utf8),
              let tool = object["tool_input"] as? [String:Any],
              tool["file_path"] as? String == fixture.appendingPathComponent(role+"-marker.txt").path,
              tool["content"] as? String == "AGENTDASH_EXP_I2_FIXED_MARKER"
        else { return }
        let directory = try root.child("respond-invocations",privateMode:true)
        guard let raw = try directory.read(ticket.uuidString + ".json",limit:4096) else { return }
        let prepared = try BridgeJSON.decode(RespondInvocationStore.Permit.self,raw.data)
        let store = try RespondInvocationStore(root:fixture)
        let caller = RespondClientIdentity.directCaller()
        let grant = try store.authorize(id:ticket,sessionID:session)
        let unchangedRecheck = try grant.map { try store.stillAuthorized($0,sessionID:session) }
        let observed = Observation(ticket:ticket,actual:caller,matchesPreparedProcess:caller == prepared.launcher,
                                   matchesPreparedSession:session == prepared.session.uuidString.lowercased(),
                                   expired:clock_gettime_nsec_np(CLOCK_MONOTONIC) >= prepared.expires,authorized:grant != nil,
                                   unchangedRecheck:unchangedRecheck)
        try root.put(BridgeJSON.encode(observed),name:role+"-binding.json")
        if role == "replaced", let grant {
            let end = DispatchTime.now().uptimeNanoseconds + 5_000_000_000
            while DispatchTime.now().uptimeNanoseconds < end {
                if try root.read(role+"-recheck",limit:8) != nil {
                    let valid = try store.stillAuthorized(grant,sessionID:session)
                    try root.put(BridgeJSON.encode(valid),name:role+"-after-replace.json")
                    break
                }
                Thread.sleep(forTimeInterval:0.025)
            }
        }
    }

    private static func readBounded() -> Data? {
        let limit = 256*1024, deadline = DispatchTime.now().uptimeNanoseconds + 20_000_000
        var input = Data(), chunk = [UInt8](repeating:0,count:8192)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return nil }
            var event = pollfd(fd:STDIN_FILENO,events:Int16(POLLIN),revents:0)
            guard poll(&event,1,Int32((deadline-now+999_999)/1_000_000)) > 0 else { return nil }
            let count = Darwin.read(STDIN_FILENO,&chunk,min(chunk.count,limit-input.count+1))
            if count == 0 { return input }
            guard count > 0, input.count+count <= limit else { return nil }
            input.append(contentsOf:chunk.prefix(count))
        }
    }
}
