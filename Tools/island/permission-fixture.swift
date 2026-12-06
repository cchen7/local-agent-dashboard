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
            let prefix = "AgentDashboard-IslandQA-"
            let appFixture = fixture.deletingLastPathComponent().path == "/private/tmp" && fixture.lastPathComponent.hasPrefix(prefix)
                && UUID(uuidString:String(fixture.lastPathComponent.dropFirst(prefix.count))) != nil
            guard home.lastPathComponent == "home", fixture.lastPathComponent.hasPrefix("mailbox-") || appFixture
            else { throw BridgeFailure.unowned }
            // Foundation can render the real /private/tmp path as /tmp.
            // Decide path safety by the no-follow descriptor walk instead.
            let dir = try BridgeDirectory.anchor(fixture,privateMode:true)
            let heldHome = try dir.child("home",privateMode:true)
            let spool = home.appendingPathComponent(".agent-dashboard/island",isDirectory:true)
            switch args[0] {
            case "init" where args.count == 2:
                try prepare(home:heldHome)
            case "reader" where args.count == 2:
                try runReader(home:home,spool:spool,dir:dir)
            case "hook" where args.count == 4, "questionHook" where args.count == 4, "planHook" where args.count == 4:
                guard let island = Int(args[2]), let client = Int(args[3]) else { throw BridgeFailure.badConfiguration }
                let kind: BridgePermissionKind = switch args[0] {
                case "questionHook": .questionFixture
                case "planHook": .planFixture
                default: .writeFixture
                }
                try runHook(spool:spool,fixture:fixture,dir:dir,island:island,client:client,kind:kind)
            default: throw BridgeFailure.unsupported
            }
        } catch {
            // The test callback follows the verified no-output release path.
            if !["hook","questionHook","planHook"].contains(args.first ?? "") {
                FileHandle.standardError.write(Data("permission fixture setup/reader failed\n".utf8))
                exit(2)
            }
        }
    }

    private static func prepare(home: BridgeDirectory) throws {
        let spool = try home.child(".agent-dashboard",create:true,privateMode:true).child("island",create:true,privateMode:true)
        for area in ["events","sessions","requests","responses"] {
            _ = try spool.child(area,create:true,privateMode:true)
        }
        let status=BridgeInstallStatus(v:1,updatedAt:.now,agents:BridgeAgent.allCases.map {
            .init(agent:$0,state:.notInstalled,configPath:$0.configPath)
        })
        try spool.put(BridgeJSON.encode(status),name:"installer-status.json")
    }

    private static func runReader(home: URL, spool: URL, dir: BridgeDirectory) throws {
        let reader = try IslandSpool(selectedDirectory:spool,hostHome:home).acquirePermissionReader()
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

    private struct PinnedPlan {
        let name: String
        let directory: BridgeDirectory
        let file: BridgeDirectory.File

        init?(tool: [String:Any], fixture: URL, root: BridgeDirectory) throws {
            let prefix = fixture.appendingPathComponent("plans",isDirectory:true).path + "/"
            guard Set(tool.keys) == ["plan","planFilePath"], let plan = tool["plan"] as? String,
                  plan.utf8.elementsEqual(IslandPlanFixture.markdown.utf8),
                  let path = tool["planFilePath"] as? String, path.hasPrefix(prefix) else { return nil }
            let name = String(path.dropFirst(prefix.count))
            guard name.hasSuffix(".md"), (4...180).contains(name.utf8.count), name.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0)
            }) else { return nil }
            let directory = try root.child("plans",privateMode:true)
            guard let file = try directory.read(name,limit:4096), file.data == Data(plan.utf8) else { return nil }
            self.name = name; self.directory = directory; self.file = file
        }

        func isCurrent(in root: BridgeDirectory) throws -> Bool {
            try root.checkPrivateChild("plans",held:directory)
            guard let current = try directory.read(name,limit:4096) else { return false }
            return current.inode == file.inode && current.mode == file.mode && current.data == file.data
        }
    }

    private static func runHook(spool: URL, fixture: URL, dir: BridgeDirectory, island: Int, client: Int,
                                kind: BridgePermissionKind) throws {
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
              object["permission_mode"] as? String == (kind == .planFixture ? "plan" : "default"),
              let session=object["session_id"] as? String,
              let expected=try dir.read("session-id",limit:64), String(data:expected.data,encoding:.utf8)==session,
              let tool=object["tool_input"] as? [String:Any]
        else { return }
        let plan: PinnedPlan?
        switch kind {
        case .respondWrite, .respondQuestion, .respondPlan, .codexShellNotice: return
        case .writeFixture:
            plan = nil
            guard object["tool_name"] as? String == "Write",
                  tool["file_path"] as? String == fixture.appendingPathComponent("synthetic-exp-marker.txt").path,
                  tool["content"] as? String == "AGENTDASH_EXP_I2_FIXED_MARKER" else { return }
        case .questionFixture:
            plan = nil
            guard object["tool_name"] as? String == "AskUserQuestion" else { return }
            let knownQuestions = try JSONSerialization.jsonObject(with:JSONEncoder().encode(IslandQuestionFixture.questions))
            // Compare the entire original input, including types and order.
            // A decoded subset would accept extra fields or ambiguous shapes.
            guard try JSONSerialization.data(withJSONObject:tool,options:.sortedKeys) ==
                JSONSerialization.data(withJSONObject:["questions":knownQuestions],options:.sortedKeys)
            else { return }
        case .planFixture:
            guard object["tool_name"] as? String == "ExitPlanMode",
                  let pinned = try PinnedPlan(tool:tool,fixture:fixture,root:dir) else { return }
            plan = pinned
        }
        try dir.put(Data([1]),name:"hook-validated")
        let box=try IslandPermissionMailbox(directory:spool)
        guard let pending=try box.open(sessionID:session,islandSeconds:island,hookSeconds:client,kind:kind) else { return }
        defer { try? box.discard(pending) }
        while true {
            switch box.poll(pending) {
            case .released: return
            case .waiting: Thread.sleep(forTimeInterval:0.03)
            case .decided(let decision):
                let body: [String:Any]
                switch (kind,decision) {
                case (.writeFixture,.allowOnce): body=["behavior":"allow"]
                case (.writeFixture,.deny(let reason)): body=["behavior":"deny","message":reason ?? "Denied in fixture"]
                case (.questionFixture,.answerQuestion(let selections)):
                    guard let answers = IslandQuestionFixture.answers(selections,for:IslandQuestionFixture.questions)
                    else { return }
                    var updated = tool
                    updated["answers"] = answers
                    body=["behavior":"allow","updatedInput":updated]
                case (.planFixture,.approvePlan(let mode)):
                    guard let plan, try plan.isCurrent(in:dir) else { return }
                    body=["behavior":"allow","updatedInput":tool,"updatedPermissions":[
                        ["type":"setMode","mode":mode.rawValue,"destination":"session"]
                    ]]
                case (.planFixture,.planFeedback(let text)):
                    guard let plan, try plan.isCurrent(in:dir) else { return }
                    body=["behavior":"deny","message":text]
                default: return
                }
                let wire: [String:Any] = ["hookSpecificOutput":["hookEventName":"PermissionRequest","decision":body]]
                FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:wire,options:.sortedKeys))
                return
            }
        }
    }
}
