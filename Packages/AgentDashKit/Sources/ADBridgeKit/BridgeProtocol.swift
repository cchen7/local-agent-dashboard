import Darwin
import Foundation

public enum BridgeAgent: String, CaseIterable, Codable, Sendable {
    case claude, copilot, codex
    public var configPath: String {
        switch self {
        case .claude: "~/.claude/settings.json"; case .copilot: "~/.copilot/hooks/agent-dashboard.json"
        case .codex: "~/.codex/hooks.json"
        }
    }
    public var displayName: String {
        switch self { case .claude: "Claude Code"; case .copilot: "Copilot CLI"; case .codex: "Codex CLI" }
    }
    /// Every registered non-blocking callback. The first three are the original
    /// registration; later ones are added by a confirmed reinstall.
    package var callbacks: [String] {
        switch self { case .claude: ["SessionStart","UserPromptSubmit","SessionEnd","Notification","Stop","StopFailure"]
        case .copilot: ["sessionStart","userPromptSubmitted","sessionEnd","notification","agentStop"]
        // Codex CLI 0.174.0 (EXP-I1): no SessionEnd (absent on /exit, a
        // different session ID on Ctrl-C) and no blocking-capable entry.
        case .codex: ["SessionStart","UserPromptSubmit","Stop","Interrupt"] }
    }
    /// A registration with these keeps working; it lacks only later callbacks.
    package var requiredCallbacks: [String] { Array(callbacks.prefix(self == .codex ? 4 : 3)) }
    package func kind(of callback: String) -> BridgeEventKind? {
        switch callback {
        case "SessionStart","sessionStart": .sessionStart
        case "UserPromptSubmit","userPromptSubmitted": .promptSubmit
        case "SessionEnd","sessionEnd": .sessionEnd
        case "Notification","notification": .permissionNotice
        // Codex reports Escape as `Interrupt`; the turn ends without a reply.
        case "Stop","agentStop","Interrupt": .turnStop
        case "StopFailure": .turnFail
        default: nil
        }
    }
}

public enum BridgeEventKind: String, Codable, Sendable {
    case sessionStart = "session_start", promptSubmit = "prompt_submit", sessionEnd = "session_end"
    /// The CLI shows its own permission prompt (EXP-I1). Not a request.
    case permissionNotice = "notify_permission"
    /// The turn ended normally, or with an API failure.
    case turnStop = "turn_stop", turnFail = "turn_fail"
    package var isBoundary: Bool { self == .sessionStart || self == .sessionEnd }
}
public struct BridgeTerminal: Codable, Equatable, Sendable {
    public let bundleID: String
    public let cwd: String?
    public let tty: String?
    public let terminalSessionID, iTermSessionID, tmuxPane: String?
    public let insideTmux: Bool?
    public let process: BridgeProcessIdentity?
    public let ptyGeneration: BridgePTYGeneration?
    enum CodingKeys: String, CodingKey {
        case bundleID = "bundle_id", cwd, tty, terminalSessionID = "terminal_session_id", iTermSessionID = "iterm_session_id",
             tmuxPane = "tmux_pane", insideTmux = "inside_tmux", process, ptyGeneration = "pty_generation"
    }
    static let known: Set<String> = [
        "com.apple.Terminal","com.googlecode.iterm2","com.mitchellh.ghostty",
        "com.microsoft.VSCode","com.microsoft.VSCodeInsiders","com.openai.codex","com.github.githubapp",
        "org.alacritty","io.alacritty","org.wezfurlong.wezterm","dev.warp.Warp-Stable","net.kovidgoyal.kitty"
    ]
    static func cleanPath(_ raw: String?) -> String? {
        guard let raw, raw.hasPrefix("/"), raw.utf8.count <= 2048,
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !raw.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }),
              SecretMasker.mask(raw) == raw else { return nil }
        return raw
    }
    static func cleanTTY(_ raw: String?) -> String? {
        guard let raw, raw.hasPrefix("/dev/tty"), raw.count <= 32,
              !raw.dropFirst(8).isEmpty,
              raw.dropFirst(8).utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) }) else { return nil }
        return raw
    }
    static func capture(agent: BridgeAgent, environment: [String:String], cwd: String?, tty: String?,
                        from parent: Int32?) -> Self? {
        let programs = ["Apple_Terminal":"com.apple.Terminal","iTerm.app":"com.googlecode.iterm2",
                        "ghostty":"com.mitchellh.ghostty","vscode":"com.microsoft.VSCode"]
        let explicit = environment["__CFBundleIdentifier"]
        guard let bundle = explicit ?? programs[environment["TERM_PROGRAM"] ?? ""], known.contains(bundle) else { return nil }
        let process = parent.flatMap { BridgeProcessIdentity.ancestor(from:$0,bundleID:bundle) }
        let insideTmux = environment["TMUX"] != nil || environment["TMUX_PANE"] != nil
        let livePTY: (path: String, generation: BridgePTYGeneration)?
        if bundle == "com.apple.Terminal", let parent, parent == getppid(), let process, !insideTmux {
            if let current = BridgePTYGeneration.captureCurrent(claimedTTY:tty) { livePTY = current }
            else if tty == nil, agent == .claude,
                    let controlled = BridgePTYGeneration.captureDetachedClaude(),
                    BridgeProcessIdentity.ancestor(from:parent,bundleID:bundle) == process {
                livePTY = controlled
            } else { livePTY = nil }
        } else { livePTY = nil }
        return .init(bundleID: bundle, cwd: cleanPath(cwd), tty: livePTY?.path ?? cleanTTY(tty),
                     terminalSessionID: cleanToken(environment["TERM_SESSION_ID"]),
                     iTermSessionID: cleanToken(environment["ITERM_SESSION_ID"]),
                     tmuxPane: cleanPane(environment["TMUX_PANE"]),
                     insideTmux:insideTmux,process:process,ptyGeneration:livePTY?.generation)
    }
    private static func cleanToken(_ s: String?) -> String? {
        guard let s, !s.isEmpty, s.utf8.count <= 128, SecretMasker.mask(s) == s,
              s.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,58,95].contains($0) })
        else { return nil }
        return s
    }

    /// iTerm2 3.7.9 exports the same `w…t…p…:GUID` in both variables.
    /// Window, tab and pane numbers can change; only the GUID survives a move.
    public var iTermSessionGUID: UUID? {
        guard bundleID == "com.googlecode.iterm2", insideTmux == false, tmuxPane == nil,
              let token = iTermSessionID, token == terminalSessionID,
              Self.cleanToken(token) == token else { return nil }
        let fields = token.split(separator:":",omittingEmptySubsequences:false)
        guard fields.count == 2,
              fields[0].range(of:#"^w[0-9]+t[0-9]+p[0-9]+$"#,options:.regularExpression) != nil
        else { return nil }
        return UUID(uuidString:String(fields[1]))
    }

    private static func cleanPane(_ s: String?) -> String? {
        guard let s, s.first == "%", (2...12).contains(s.utf8.count),
              s.utf8.dropFirst().allSatisfy({ (48...57).contains($0) }) else { return nil }
        return s
    }
    var valid: Bool { Self.known.contains(bundleID) && Self.cleanPath(cwd) == cwd && Self.cleanTTY(tty) == tty
        && Self.cleanToken(terminalSessionID) == terminalSessionID && Self.cleanToken(iTermSessionID) == iTermSessionID
        && Self.cleanPane(tmuxPane) == tmuxPane && (process?.valid ?? true)
        && (ptyGeneration == nil || (ptyGeneration?.valid == true && bundleID == "com.apple.Terminal"
            && process != nil && tty?.hasPrefix("/dev/ttys") == true && (tty?.utf8.count ?? 0) > 9
            && insideTmux == false && tmuxPane == nil)) }

}
public struct BridgeEvent: Identifiable, Codable, Equatable, Sendable {
    public let v: Int
    public let kind: String
    public let id: UUID
    public let agent: BridgeAgent
    public let installationID: UUID
    public let event: BridgeEventKind
    public let sessionID: String
    public let timestamp: Date
    public let terminal: BridgeTerminal?
    public let sourceProcess: BridgeProcessIdentity?

    package init(v: Int, kind: String, id: UUID, agent: BridgeAgent, installationID: UUID,
                 event: BridgeEventKind, sessionID: String, timestamp: Date, terminal: BridgeTerminal?,
                 sourceProcess: BridgeProcessIdentity? = nil) {
        self.v = v; self.kind = kind; self.id = id; self.agent = agent; self.installationID = installationID
        self.event = event; self.sessionID = sessionID; self.timestamp = timestamp
        self.terminal = terminal; self.sourceProcess = sourceProcess
    }

    enum CodingKeys: String, CodingKey {
        case v,kind,id,agent,event,sessionID = "session_id",timestamp = "ts",terminal,installationID = "installation_id",
             sourceProcess = "source_process"
    }
    static func validID(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 128 && s != "." && s != ".." && s.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,95].contains($0)
        } && SecretMasker.mask(s) == s
    }
    var valid: Bool { v == 1 && kind == "event" && Self.validID(sessionID) && (terminal?.valid ?? true)
        && (0..<253_402_300_800).contains(timestamp.timeIntervalSince1970)
        && (sourceProcess == nil || (event == .sessionStart && sourceProcess?.valid == true
            && terminal?.insideTmux == false && terminal?.tmuxPane == nil
            && terminal?.process != nil && terminal?.process != sourceProcess)) }
}
public struct BridgeBatch: Sendable {
    public let events: [BridgeEvent]
    public let rejected, unknownVersion: Int
    public let hasMore: Bool
}
public enum BridgeInstallState: String, Codable, Sendable { case installed, notInstalled, error }
public struct BridgeInstallRow: Codable, Equatable, Sendable {
    public let agent: BridgeAgent
    public let state: BridgeInstallState
    public let configPath: String
    public let installationID: UUID?
    /// Installed and working, but a confirmed reinstall would add callbacks
    /// that this version understands (absent in records from older installers).
    public let updateAvailable: Bool?
    package init(agent: BridgeAgent, state: BridgeInstallState, configPath: String, installationID: UUID? = nil,
                 updateAvailable: Bool? = nil) {
        self.agent = agent; self.state = state; self.configPath = configPath; self.installationID = installationID
        self.updateAvailable = updateAvailable
    }
}
public struct BridgeInstallStatus: Codable, Equatable, Sendable {
    public let v: Int
    public let updatedAt: Date
    public let agents: [BridgeInstallRow]
    package init(v: Int, updatedAt: Date, agents: [BridgeInstallRow]) { self.v = v; self.updatedAt = updatedAt; self.agents = agents }

    public var installations: [BridgeAgent:UUID] {
        Dictionary(uniqueKeysWithValues:agents.compactMap { row in
            guard row.state == .installed, let id = row.installationID else { return nil }
            return (row.agent,id)
        })
    }
}
package enum BridgeJSON {
    // One configured coder each; they hold no state between calls.
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted)))
        }
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer(); let value = try c.decode(String.self)
            if let date = try? Date(value, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted)) { return date }
            return try Date(value, strategy: .iso8601)
        }
        return d
    }()
    package static func encode<T: Encodable>(_ value: T) throws -> Data { try encoder.encode(value) }
    package static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T { try decoder.decode(type, from: data) }
}

/// Only observed lifecycle hooks are parsed. No tool arguments, prompts,
/// messages, errors, transcript paths, free text or decisions are written to disk.
public enum BridgeInput {
    public static func event(agent: BridgeAgent, installationID: UUID, callback: String, input: Data,
                             environment: [String:String], tty: String? = nil, parent: Int32? = nil,
                             now: Date = .now) throws -> BridgeEvent? {
        if agent == .claude, environment["GROK_SESSION_ID"] != nil || environment["GROK_HOOK_EVENT"] != nil { return nil }
        // The Codex desktop app's backend can read the same personal hooks file
        // (EXP-I5); it is untested, so it stays Observe when it identifies itself.
        if agent == .codex, environment["__CFBundleIdentifier"] == "com.openai.codex" { return nil }
        guard agent.callbacks.contains(callback), let action = agent.kind(of: callback) else { throw BridgeFailure.unsupported }
        guard input.count <= 256 * 1024, let p = try JSONSerialization.jsonObject(with: input) as? [String:Any],
              let sid = p[agent == .copilot ? "sessionId" : "session_id"] as? String, BridgeEvent.validID(sid),
              agent == .copilot || (p["hook_event_name"] as? String) == callback else { throw BridgeFailure.badConfiguration }
        // Other notifications (idle reminders, authentication) are not
        // the user's attention to a pending terminal decision.
        if action == .permissionNotice, p["notification_type"] as? String != "permission_prompt" { return nil }
        let terminal = action == .sessionStart
            ? BridgeTerminal.capture(agent:agent,environment:environment,cwd:p["cwd"] as? String,tty:tty,from:parent)
            : nil
        let source: BridgeProcessIdentity?
        if let parent, parent == getppid(), let target = terminal?.process, terminal?.insideTmux == false,
           environment["ZELLIJ"] == nil, environment["ZELLIJ_SESSION_NAME"] == nil, let caller = BridgeProcessIdentity.running(parent), caller != target, parent == getppid() {
            source = caller
        } else { source = nil }
        return .init(v: 1, kind: "event", id: UUID(), agent: agent, installationID: installationID, event: action, sessionID: sid,
                     timestamp:now,terminal:terminal,sourceProcess:source)
    }
}
