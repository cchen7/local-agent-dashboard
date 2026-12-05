#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
import Darwin
import Foundation

// Shared lifecycle registrations stay silent. A separate tool-specific
// launch entry is admitted only by a live, opted-in reader.
func notify(home: URL, arguments args: [String]) throws {
    if args.count == 3, args[0] == "--notify-codex-shell", args[1].hasPrefix("/"),
       let permit = UUID(uuidString:args[2]), permit.uuidString == args[2] {
        try notifyCodexShell(spool:URL(fileURLWithPath:args[1],isDirectory:true),permit:permit)
        return
    }
    if args.count == 3, let callback = RespondTool.callback(args[0]), args[1].hasPrefix("/"),
       let permit = UUID(uuidString:args[2]) {
        try respond(spool:URL(fileURLWithPath:args[1],isDirectory:true),permit:permit,tool:callback.tool,bound:callback.bound)
        return
    }
    guard args.count == 6, args[0] == "--agent", let agent = BridgeAgent(rawValue:args[1]),
          args[2] == "--event", agent.callbacks.contains(args[3]),
          args[4] == "--installation", let installation = UUID(uuidString:args[5]) else { return }
    let env = ProcessInfo.processInfo.environment
    if agent == .claude && (env["GROK_SESSION_ID"] != nil || env["GROK_HOOK_EVENT"] != nil) { return }
    guard let bytes = readInput() else { return }
    let tty = ttyname(STDERR_FILENO).flatMap { String(validatingCString:$0) }
    guard let event = try BridgeInput.event(agent:agent,installationID:installation,
                                            callback:args[3],input:bytes,environment:env,tty:tty,parent:getppid()) else { return }
    let dir = home.appendingPathComponent(".agent-dashboard/island")
    let spool = IslandSpool(directory:dir)
    try spool.registeredWriter().record(event)
}

private func notifyCodexShell(spool: URL, permit: UUID) throws {
    guard RespondWriteLaunch.validSpool(spool) else { return }
    let mailbox = try IslandPermissionMailbox(directory:spool,lane:.codexShell)
    guard let owner = try mailbox.currentRespondOwner(), let bytes = readInput(),
          let input = try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
          let notice = CodexShellNoticeInput(input) else { return }
    let store = try CodexShellInvocationStore(root:spool)
    guard let grant = try store.claim(id:permit,session:notice.session,turn:notice.turn,
                                      workspace:notice.workspace,owner:owner),
          try store.isCurrent(grant) else { return }
    // A six-second notice, not an outstanding approval. No command, directory,
    // free-form text or response is written, and the callback never waits.
    _ = try mailbox.open(sessionID:permit.uuidString,islandSeconds:6,hookSeconds:11,
                         kind:.codexShellNotice,expectedOwner:grant.owner,sourceProcess:grant.launcher)
}

private func respond(spool: URL, permit: UUID, tool: RespondTool, bound: Bool) throws {
    let callbackStart = ContinuousClock.now
    let env = ProcessInfo.processInfo.environment
    guard env["GROK_SESSION_ID"] == nil, env["GROK_HOOK_EVENT"] == nil,
          RespondWriteLaunch.validSpool(spool) else { return }
    let mailbox = try IslandPermissionMailbox(directory:spool,lane:.respond)
    guard let owner = try mailbox.currentRespondOwner(), let bytes = readInput(),
          let input = try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
          input["hook_event_name"] as? String == "PermissionRequest",
          input["tool_name"] as? String == tool.rawValue,
          input["permission_mode"] as? String == (tool == .plan ? "plan" : "default"),
          let session = input["session_id"] as? String, let arguments = input["tool_input"] as? [String:Any]
    else { return }
    let store = try RespondInvocationStore(root:spool)
    guard let grant = try store.authorize(id:permit,sessionID:session,tool:tool,bound:bound),
          grant.permit.readerOwner == owner else { return }

    var question: RespondQuestion?, write: RespondWritePreview?, plan: RespondPlan?
    let kind: BridgePermissionKind
    switch tool {
    case .write:
        guard Set(arguments.keys) == ["file_path","content"], let target = arguments["file_path"] as? String,
              let contents = arguments["content"] as? String,
              let preview = RespondWritePreview(target:target,directory:input["cwd"] as? String,contents:contents)
        else { return }
        write = preview; kind = .respondWrite
    case .question:
        guard let decoded = RespondQuestion(arguments) else { return }
        question = decoded; kind = .respondQuestion
    case .plan:
        guard let directory = grant.permit.planDirectory, let pinned = try RespondPlan(binding:directory,arguments:arguments)
        else { return }
        plan = pinned; kind = .respondPlan
    }
    guard try store.isUnchanged(grant) else { return }
    let timeout = grant.permit.reviewTimeout
    let instant = ContinuousClock.now
    let elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC)
    guard elapsed < grant.permit.expires else { return }
    let permitDeadline = instant + .nanoseconds(Int64(grant.permit.expires - elapsed))
    let hookDeadline = callbackStart + .seconds(timeout.hookSeconds - 5)
    guard let pending = try mailbox.open(sessionID:session,islandSeconds:timeout.rawValue,
                                         hookSeconds:timeout.hookSeconds,
                                         kind:kind,writePreview:write,questionPreview:question?.preview,
                                         planPreview:plan?.preview,expectedOwner:owner,sourceProcess:grant.permit.launcher,
                                         latestDeadline:min(permitDeadline,hookDeadline))
    else { return }
    defer { try? mailbox.discard(pending) }
    while clock_gettime_nsec_np(CLOCK_MONOTONIC) < grant.permit.expires {
        switch mailbox.poll(pending) {
        case .released: return
        case .waiting: Thread.sleep(forTimeInterval:0.03)
        case .decided(let decision):
            let answer: [String:Any]
            switch (tool,decision) {
            case (.write,.allowOnce): answer = ["behavior":"allow"]
            case (.write,.deny(let reason)):
                answer = ["behavior":"deny","message":reason ?? "User denied this Write in Agent Dashboard."]
            case (.question,.answerQuestion(let selections)):
                guard let updated = question?.updatedInput(selections) else { return }
                answer = ["behavior":"allow","updatedInput":updated]
            case (.plan,.approvePlan(.manual)):
                answer = ["behavior":"allow","updatedInput":arguments,
                          "updatedPermissions":[["type":"setMode","mode":"default","destination":"session"]]]
            case (.plan,.planFeedback(let text)):
                guard RespondPlanPreview.acceptsFeedback(text) else { return }
                answer = ["behavior":"deny","message":text]
            default: return
            }
            let output = ["hookSpecificOutput":["hookEventName":"PermissionRequest","decision":answer]] as [String:Any]
            let data = try JSONSerialization.data(withJSONObject:output,options:.sortedKeys)
            guard try store.stillAuthorized(grant,sessionID:session) else { return }
            if let plan, try !plan.stillMatches() { return }
            guard try store.isUnchanged(grant) else { return }
            guard try mailbox.isCurrent(pending) else { return }
            if let plan, try !plan.hasOriginalRevision() { return }
            guard ContinuousClock.now < pending.deadline,
                  clock_gettime_nsec_np(CLOCK_MONOTONIC) < grant.permit.expires else { return }
            FileHandle.standardOutput.write(data)
            return
        }
    }
}

private func readInput() -> Data? {
    let maxBytes = 256 * 1024
    var bytes = Data(), chunk = [UInt8](repeating: 0, count: 8192)
    // Malformed callers may leave stdin open. A lifecycle notification must
    // not hold that client up waiting for EOF or an indefinitely slow writer.
    let deadline = DispatchTime.now().uptimeNanoseconds + 20_000_000
    while true {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadline else { return nil }
        var event = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&event, 1, Int32((deadline - now + 999_999) / 1_000_000)) > 0 else { return nil }
        let n = Darwin.read(STDIN_FILENO, &chunk, min(chunk.count, maxBytes - bytes.count + 1))
        if n == 0 { break }
        guard n > 0 && bytes.count + n <= maxBytes else { return nil }
        bytes.append(contentsOf: chunk.prefix(n))
    }
    return bytes
}
