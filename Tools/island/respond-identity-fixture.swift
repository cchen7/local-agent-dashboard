// Standalone signed developer witness. It never writes hook output and is not bundled.
import Darwin
import Foundation

@main private enum IdentityFixture {
    private struct Receipt: Encodable {
        let parent: BridgeProcessIdentity?
        let approvedCaller: BridgeProcessIdentity?
        let staleGenerationRejected: Bool?
        let checkNanos: UInt64
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.count == 2, args[0] == "verify" {
            let start = DispatchTime.now().uptimeNanoseconds
            let valid = RespondClientIdentity.matchesExecutable(URL(fileURLWithPath:args[1]))
            print("valid=\(valid) nanos=\(DispatchTime.now().uptimeNanoseconds-start)")
            exit(valid ? 0 : 1)
        }
        guard args.count == 3, args[0] == "observe", args[1].hasPrefix("/private/tmp/"),
              ["opted", "sibling", "unrelated", "wrapper"].contains(args[2]),
              ProcessInfo.processInfo.environment["AGENTDASH_RESPOND_IDENTITY_FIXTURE"] == "1"
        else { return }
        do { try observe(URL(fileURLWithPath:args[1],isDirectory:true),role:args[2]) } catch { return }
    }

    private static func observe(_ fixture: URL, role: String) throws {
        let prefix = "AgentDashboard-IslandQA-"
        let leaf = fixture.lastPathComponent
        guard fixture.deletingLastPathComponent().path == "/private/tmp", leaf.hasPrefix(prefix),
              UUID(uuidString:String(leaf.dropFirst(prefix.count))) != nil else { return }
        let root = try BridgeDirectory.anchor(fixture,privateMode:true)
        let limit = 256*1024
        var input = Data(), chunk = [UInt8](repeating:0,count:8192)
        let end = DispatchTime.now().uptimeNanoseconds + 20_000_000
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < end else { return }
            var event = pollfd(fd:STDIN_FILENO,events:Int16(POLLIN),revents:0)
            guard poll(&event,1,Int32((end-now+999_999)/1_000_000)) > 0 else { return }
            let count = Darwin.read(STDIN_FILENO,&chunk,min(chunk.count,limit-input.count+1))
            if count == 0 { break }
            guard count > 0, input.count+count <= limit else { return }
            input.append(contentsOf:chunk.prefix(count))
        }
        guard let object = try JSONSerialization.jsonObject(with:input) as? [String:Any],
              object["hook_event_name"] as? String == "PermissionRequest",
              object["permission_mode"] as? String == "default", object["tool_name"] as? String == "Write",
              let expected = try root.read(role+"-session",limit:64),
              object["session_id"] as? String == String(data:expected.data,encoding:.utf8),
              let tool = object["tool_input"] as? [String:Any],
              tool["file_path"] as? String == fixture.appendingPathComponent(role+"-marker.txt").path,
              tool["content"] as? String == "AGENTDASH_EXP_I2_FIXED_MARKER"
        else { return }
        let start = DispatchTime.now().uptimeNanoseconds
        let parent = BridgeProcessIdentity.running(getppid())
        let caller = RespondClientIdentity.directCaller()
        let elapsed = DispatchTime.now().uptimeNanoseconds-start
        let stale = caller.map {
            !RespondClientIdentity.matchesRunningProcess(.init(pid:$0.pid,startedAtMicros:$0.startedAtMicros-1))
        }
        let receipt = Receipt(parent:parent,approvedCaller:caller,staleGenerationRejected:stale,checkNanos:elapsed)
        try root.put(JSONEncoder().encode(receipt),name:role+"-identity.json")
    }
}
