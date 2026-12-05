#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
import Darwin
import Foundation

// This process has no decision-producing path. Every outcome is silent exit 0.
func notify(home: URL, arguments args: [String]) throws {
    guard args.count == 6, args[0] == "--agent", let agent = BridgeAgent(rawValue:args[1]),
          args[2] == "--event", agent.callbacks.contains(args[3]),
          args[4] == "--installation", let installation = UUID(uuidString:args[5]) else { return }
    let env = ProcessInfo.processInfo.environment
    if agent == .claude && (env["GROK_SESSION_ID"] != nil || env["GROK_HOOK_EVENT"] != nil) { return }
    let maxBytes = 256 * 1024
    var bytes = Data(), chunk = [UInt8](repeating: 0, count: 8192)
    // Malformed callers may leave stdin open. A lifecycle notification must
    // not hold that client up waiting for EOF or an indefinitely slow writer.
    let deadline = DispatchTime.now().uptimeNanoseconds + 20_000_000
    while true {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadline else { return }
        var event = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&event, 1, Int32((deadline - now + 999_999) / 1_000_000)) > 0 else { return }
        let n = Darwin.read(STDIN_FILENO, &chunk, min(chunk.count, maxBytes - bytes.count + 1))
        if n == 0 { break }
        guard n > 0 && bytes.count + n <= maxBytes else { return }
        bytes.append(contentsOf: chunk.prefix(n))
    }
    let tty = ttyname(STDERR_FILENO).flatMap { String(validatingCString:$0) }
    guard let event = try BridgeInput.event(agent:agent,installationID:installation,
                                            callback:args[3],input:bytes,environment:env,tty:tty,parent:getppid()) else { return }
    let dir = home.appendingPathComponent(".agent-dashboard/island")
    let spool = IslandSpool(directory:dir)
    guard try spool.installerStatus()?.installations[agent] == installation else { return }
    try spool.record(event)
}
