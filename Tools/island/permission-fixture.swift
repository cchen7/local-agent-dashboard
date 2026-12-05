// Developer-only executable, compiled separately from both shipped helpers.
import Darwin
import Foundation

@main private enum PermissionFixture {
    private struct Intent: Decodable {
        let id: UUID
        let action: String
        let reason: String?
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            guard ProcessInfo.processInfo.environment["AGENTDASH_PERMISSION_FIXTURE"] == "1",
                  args.count >= 2, args[1].hasPrefix("/") else { throw BridgeFailure.unowned }
            let home = URL(fileURLWithPath:args[1],isDirectory:true)
            let fixture = home.deletingLastPathComponent()
            guard home.lastPathComponent == "home", fixture.lastPathComponent.hasPrefix("mailbox-"),
                  fixture.resolvingSymlinksInPath().path == fixture.path
            else { throw BridgeFailure.unowned }
            let dir = try BridgeDirectory.anchor(fixture,privateMode:true)
            let spool = home.appendingPathComponent(".agent-dashboard/island",isDirectory:true)
            switch args[0] {
            case "init" where args.count == 2:
                try prepare(home:home,spool:spool)
            case "reader" where args.count == 2:
                try runReader(home:home,spool:spool,dir:dir)
            case "hook" where args.count == 4:
                guard let island = Int(args[2]), let client = Int(args[3]) else { throw BridgeFailure.badConfiguration }
                try runHook(spool:spool,fixture:fixture,dir:dir,island:island,client:client)
            default: throw BridgeFailure.unsupported
            }
        } catch {
            // The test callback follows the verified no-output release path.
            if args.first != "hook" {
                FileHandle.standardError.write(Data("permission fixture setup/reader failed\n".utf8))
                exit(2)
            }
        }
    }

    private static func prepare(home: URL, spool: URL) throws {
        for path in [spool.deletingLastPathComponent(),spool]+["events","sessions","requests","responses"].map({
            spool.appendingPathComponent($0,isDirectory:true)
        }) {
            try FileManager.default.createDirectory(at:path,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        let status=BridgeInstallStatus(v:1,updatedAt:.now,agents:BridgeAgent.allCases.map {
            .init(agent:$0,state:.notInstalled,configPath:$0.configPath)
        })
        try BridgeDirectory.anchor(spool,privateMode:true).put(BridgeJSON.encode(status),name:"installer-status.json")
    }

    private static func runReader(home: URL, spool: URL, dir: BridgeDirectory) throws {
        let reader = try IslandSpool(selectedDirectory:spool,hostHome:home).acquireReader()
        try dir.put(Data([1]),name:"reader-ready")
        let clock = ContinuousClock()
        let stop = clock.now + .seconds(30)
        var refresh = clock.now + .seconds(2)
        while clock.now < stop {
            if try dir.read("stop-reader",limit:8) != nil { return }
            if let file = try dir.read("test-intent.json",limit:4096) {
                let intent = try BridgeJSON.decode(Intent.self,file.data)
                guard let request = try reader.pendingPermissions().first(where:{$0.id == intent.id})
                else { throw BridgeFailure.changed }
                let choice: BridgePermissionDecision
                switch intent.action {
                case "allowOnce": choice = .allowOnce
                case "deny": choice = .deny(intent.reason)
                case "release": choice = .release
                default: throw BridgeFailure.badConfiguration
                }
                try reader.answerPermission(request,decision:choice)
                try dir.remove("test-intent.json",previous:file)
                try dir.put(Data([1]),name:"decision-transferred")
            }
            if clock.now >= refresh {
                try reader.pulse()
                refresh = clock.now + .seconds(2)
            }
            Thread.sleep(forTimeInterval:0.03)
        }
    }

    private static func runHook(spool: URL, fixture: URL, dir: BridgeDirectory, island: Int, client: Int) throws {
        let env=ProcessInfo.processInfo.environment
        guard env["GROK_SESSION_ID"] == nil, env["GROK_HOOK_EVENT"] == nil else { return }
        // A bounded read: do not wait indefinitely on a caller with no EOF.
        let limit=256*1024
        let until=DispatchTime.now().uptimeNanoseconds+20_000_000
        var input=Data(), chunk=[UInt8](repeating:0,count:8192)
        while true {
            let now=DispatchTime.now().uptimeNanoseconds
            guard now<until else { return }
            var event=pollfd(fd:STDIN_FILENO,events:Int16(POLLIN),revents:0)
            guard poll(&event,1,Int32((until-now+999_999)/1_000_000))>0 else { return }
            let n=Darwin.read(STDIN_FILENO,&chunk,min(chunk.count,limit-input.count+1))
            if n==0 { break }
            guard n>0 && input.count+n<=limit else { return }
            input.append(contentsOf:chunk.prefix(n))
        }
        guard let object=try JSONSerialization.jsonObject(with:input) as? [String:Any],
              object["hook_event_name"] as? String == "PermissionRequest",
              object["permission_mode"] as? String == "default",
              object["tool_name"] as? String == "Write",
              let session=object["session_id"] as? String,
              let expected=try dir.read("session-id",limit:64), String(data:expected.data,encoding:.utf8)==session,
              let tool=object["tool_input"] as? [String:Any],
              tool["file_path"] as? String == fixture.appendingPathComponent("synthetic-exp-marker.txt").path,
              tool["content"] as? String == "AGENTDASH_EXP_I2_FIXED_MARKER"
        else { return }
        try dir.put(Data([1]),name:"hook-validated")
        let box=try IslandPermissionMailbox(directory:spool)
        guard let pending=try box.open(sessionID:session,islandSeconds:island,hookSeconds:client) else { return }
        defer { try? box.discard(pending) }
        while true {
            switch box.poll(pending) {
            case .released: return
            case .waiting: Thread.sleep(forTimeInterval:0.03)
            case .decided(let decision):
                let body: [String:String]
                switch decision {
                case .allowOnce: body=["behavior":"allow"]
                case .deny(let reason): body=["behavior":"deny","message":reason ?? "Denied in fixture"]
                case .release: return
                }
                let wire: [String:Any] = ["hookSpecificOutput":["hookEventName":"PermissionRequest","decision":body]]
                FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:wire,options:.sortedKeys))
                return
            }
        }
    }
}
