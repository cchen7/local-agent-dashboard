#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
import Darwin
import Foundation

// Shared lifecycle registrations stay silent. A separate launch-bound Write
// entry is admitted only by a live, opted-in reader.
func notify(home: URL, arguments args: [String]) throws {
    if args.count == 3, args[0] == "--respond-write", args[1].hasPrefix("/"), let permit = UUID(uuidString:args[2]) {
        try respondWrite(spool:URL(fileURLWithPath:args[1],isDirectory:true),permit:permit)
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

private func respondWrite(spool: URL, permit: UUID) throws {
    let env = ProcessInfo.processInfo.environment
    guard env["GROK_SESSION_ID"] == nil, env["GROK_HOOK_EVENT"] == nil,
          RespondWriteLaunch.validSpool(spool) else { return }
    let mailbox = try IslandPermissionMailbox(directory:spool,lane:.respond)
    guard let owner = try mailbox.currentRespondOwner(), let bytes = readInput(),
          let input = try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
          input["hook_event_name"] as? String == "PermissionRequest",
          input["tool_name"] as? String == "Write", input["permission_mode"] as? String == "default",
          let session = input["session_id"] as? String, let tool = input["tool_input"] as? [String:Any],
          Set(tool.keys) == ["file_path","content"], let target = tool["file_path"] as? String,
          let contents = tool["content"] as? String else { return }
    let store = try RespondInvocationStore(root:spool)
    guard let grant = try store.authorize(id:permit,sessionID:session), grant.permit.readerOwner == owner,
          let preview = RespondWritePreview(target:target,directory:input["cwd"] as? String,contents:contents),
          let pending = try mailbox.open(sessionID:session,islandSeconds:RespondWriteLaunch.reviewSeconds,
                                         hookSeconds:RespondWriteLaunch.hookSeconds,kind:.respondWrite,
                                         writePreview:preview,expectedOwner:owner) else { return }
    defer { try? mailbox.discard(pending) }
    while clock_gettime_nsec_np(CLOCK_MONOTONIC) < grant.permit.expires {
        switch mailbox.poll(pending) {
        case .released: return
        case .waiting: Thread.sleep(forTimeInterval:0.03)
        case .decided(let decision):
            guard try store.stillAuthorized(grant,sessionID:session), try mailbox.currentRespondOwner() == owner,
                  ContinuousClock.now < pending.deadline else { return }
            let answer: [String:String]
            switch decision {
            case .allowOnce: answer = ["behavior":"allow"]
            case .deny: answer = ["behavior":"deny","message":"User denied this Write in Agent Dashboard."]
            default: return
            }
            let output = ["hookSpecificOutput":["hookEventName":"PermissionRequest","decision":answer]] as [String:Any]
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:output,options:.sortedKeys))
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
