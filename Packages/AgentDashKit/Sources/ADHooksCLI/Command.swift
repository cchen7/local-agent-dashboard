#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
import ADHooksKit
#endif
import Darwin
import Foundation

let usage = "adb-hooks status [--json] | install|uninstall (--agent claude|copilot|codex | --all) [--dry-run] [--yes] | prepare-respond|prepare-respond-question|prepare-respond-plan --spool PATH --cli PATH --session UUID [--review-seconds 30|60|120] | prepare-codex-notice --spool PATH --cli PATH --permit UUID"
func run(home: URL, helpersDirectory: URL, arguments: [String]) throws -> Int32 {
    var args = arguments
    guard let command = args.first else { print(usage); return 64 }
    args.removeFirst()
    if ["--help","-h","help"].contains(command) { print(usage); return 0 }
    let installer = BridgeInstaller(home: home, helpersDirectory: helpersDirectory)
    if command == "prepare-codex-notice" {
        guard args.count == 6, args[0] == "--spool", args[2] == "--cli", args[4] == "--permit",
              args[1].hasPrefix("/"), args[3].hasPrefix("/"),
              let permit = UUID(uuidString:args[5]), permit.uuidString == args[5]
        else { print(usage); return 64 }
        guard RespondClientIdentity.matchesExecutable(URL(fileURLWithPath:args[3]),client:.codexShell) else {
            let note = "adb-hooks: Agent Dashboard reminders are verified only for Homebrew Codex CLI "
                + CodexShellLaunch.verifiedVersions + "; this Codex build is not one of them.\n"
            FileHandle.standardError.write(Data(note.utf8))
            return 1
        }
        do {
            try installer.prepareCodexNotice(spool:URL(fileURLWithPath:args[1],isDirectory:true),
                                            executable:URL(fileURLWithPath:args[3]),permit:permit)
        } catch {
            // The copied launch command starts Codex without reminders next.
            let note = "adb-hooks: Agent Dashboard could not prepare reminders for this launch: it is not "
                + "ready, or this command was already used. Copy a new launch command from Settings > Island.\n"
            FileHandle.standardError.write(Data(note.utf8))
            return 1
        }
        return 0
    }
    if let tool = RespondTool(preparation:command) {
        guard args.count == 6 || args.count == 8,
              args[0] == "--spool", args[2] == "--cli", args[4] == "--session",
              args[1].hasPrefix("/"), args[3].hasPrefix("/"), let session = UUID(uuidString:args[5])
        else { print(usage); return 64 }
        let timeout: RespondReviewTimeout?
        if args.count == 8 {
            guard args[6] == "--review-seconds",
                  let choice = RespondReviewTimeout.allCases.first(where:{ String($0.rawValue) == args[7] })
            else { print(usage); return 64 }
            timeout = choice
        } else {
            timeout = nil
        }
        try installer.prepareRespond(spool:URL(fileURLWithPath:args[1],isDirectory:true),
                                     executable:URL(fileURLWithPath:args[3]),session:session,
                                     tool:tool,reviewTimeout:timeout)
        return 0
    }
    if command == "status" {
        guard args.isEmpty || args == ["--json"] else { print(usage); return 64 }
        let state = try installer.refreshStatus()
        if args == ["--json"] {
            let encoder=JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
            print(String(decoding:try encoder.encode(state),as:UTF8.self))
        } else {
            for row in state.agents {
                let update = row.updateAvailable == true ? "; run install again to add newer callbacks" : ""
                print("\(row.agent.rawValue): \(row.state.rawValue)\(update) (\(row.configPath))")
            }
        }
        return 0
    }
    guard let action = BridgeInstaller.Action(rawValue:command) else { print(usage); return 64 }
    var agents:[BridgeAgent]=[], dry=false, yes=false
    while !args.isEmpty {
        switch args.removeFirst() {
        case "--all" where agents.isEmpty: agents=BridgeAgent.allCases
        case "--agent" where agents.isEmpty && !args.isEmpty:
            guard let a = BridgeAgent(rawValue:args.removeFirst()) else { print("No verified lifecycle hooks for this agent."); return 64 }; agents=[a]
        case "--dry-run" where !dry: dry=true
        case "--yes" where !yes: yes=true
        default: print(usage); return 64
        }
    }
    guard !agents.isEmpty else { print(usage); return 64 }
    if action == .install && agents.count > 1 {
        agents = try agents.filter { agent in
            if try installer.profileExists(agent) { return true }
            print("Skipping \(agent.rawValue): no personal profile at the supported location.")
            return false
        }
    }
    // With --all, one agent's unreadable or unsafe hook file (for example a
    // symlink from a dotfile manager) does not block the others.
    var plans: [BridgeInstaller.Plan] = [], skipped = false
    for agent in agents {
        do { plans.append(try installer.plan(action,agent:agent)) }
        catch where agents.count > 1 {
            print("Skipping \(agent.rawValue): its hook file could not be changed safely (\(error)).")
            skipped = true
        }
    }
    for p in plans { print(p.summary) }
    if dry || !plans.contains(where:\.changed) { return skipped ? 1 : 0 }
    if !yes { print("Apply the changes shown above? Type yes to continue:"); guard readLine()=="yes" else { print("No changes applied."); return skipped ? 1 : 0 } }
    for p in plans { try installer.apply(p) }
    print(followUp(action, agents:plans.filter(\.changed).map(\.agent)))
    return skipped ? 1 : 0
}

/// IN-5: what the user still has to do after a confirmed change.
func followUp(_ action: BridgeInstaller.Action, agents: [BridgeAgent]) -> String {
    let list = agents.map(\.displayName)
    let names = list.count < 3 ? list.joined(separator:" and ") : list.dropLast().joined(separator:", ") + " and " + list[2]
    switch action {
    case .install:
        // Codex runs new or changed hooks only after the user trusts them.
        let trust = agents.contains(.codex)
            ? "\nCodex CLI asks you to review the new hooks when it next starts; choose to trust them so it reports to Agent Dashboard."
            : ""
        return """
        Done. \(names) sessions that were already running may not report to Agent Dashboard until restarted.\(trust)
        In Agent Dashboard, open Settings > Island and use Choose hook folder… to connect ~/.agent-dashboard/island.
        If you move or delete Agent Dashboard, run uninstall first, or run install again from the new location.
        """
    case .uninstall:
        return "Done. \(names) sessions that were already running may still try the removed hooks until restarted."
    }
}
