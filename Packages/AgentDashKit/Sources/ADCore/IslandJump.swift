import Foundation

public struct IslandProcessIdentity: Equatable, Sendable {
    public let pid: Int32
    public let startedAtMicros: UInt64

    public init(pid: Int32, startedAtMicros: UInt64) {
        self.pid = pid; self.startedAtMicros = startedAtMicros
    }
}

/// Filesystem generation of an owned PTY, independent of its reusable name.
public struct IslandPTYGeneration: Equatable, Sendable {
    public let fileSystemDevice, terminalDevice: UInt32
    public let inode: UInt64

    public init(fileSystemDevice: UInt32, terminalDevice: UInt32, inode: UInt64) {
        self.fileSystemDevice = fileSystemDevice; self.terminalDevice = terminalDevice; self.inode = inode
    }
}

/// SessionStart hints. A session PID or a terminal name is not an application identity.
public struct IslandJumpHint: Equatable, Sendable {
    public let session: SessionKey
    public let bundleID: String?
    public let tty: String?
    public let cwd: String?
    public let terminalTitle: String?
    public let process: IslandProcessIdentity?
    public let iTermSessionGUID: UUID?
    public let ptyGeneration: IslandPTYGeneration?

    public init(session: SessionKey, bundleID: String?, tty: String? = nil,
                cwd: String? = nil, terminalTitle: String? = nil, process: IslandProcessIdentity? = nil,
                iTermSessionGUID: UUID? = nil, ptyGeneration: IslandPTYGeneration? = nil) {
        self.session = session; self.bundleID = bundleID; self.tty = tty
        self.cwd = cwd; self.terminalTitle = terminalTitle
        self.process = process
        self.iTermSessionGUID = iTermSessionGUID
        self.ptyGeneration = ptyGeneration
    }
}

/// D-I4: discovering another scriptable app never extends the allow-list.
public enum IslandJumpTerminal: String, Sendable {
    case terminal = "com.apple.Terminal"
    case iTerm = "com.googlecode.iterm2"
    case ghostty = "com.mitchellh.ghostty"
}

/// Distinguish a process from a replacement with the same PID. A verification
/// grant is for the exact terminal build and OS, never just a bundle identifier.
public struct IslandJumpApp: Equatable, Sendable {
    public let bundleID: String
    public let pid: Int32
    public let launched: Date
    public let build: String
    public let version: String
    public let process: IslandProcessIdentity?

    public init(bundleID: String, pid: Int32, launched: Date, build: String, version: String,
                process: IslandProcessIdentity? = nil) {
        self.bundleID = bundleID; self.pid = pid; self.launched = launched
        self.build = build; self.version = version
        self.process = process
    }
}

/// An opaque stable object ID within one application process; tab/split ordinal
/// numbers are for the chooser label only, never a persistent selection handle.
/// For iTerm2, the ID is the native session GUID, not the tab's index.
public struct IslandJumpCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let tty, cwd, title, tabTitle: String?
    public let window, tab, split: Int

    public init(id: String, tty: String? = nil, cwd: String? = nil, title: String? = nil,
                tabTitle: String? = nil, window: Int, tab: Int, split: Int) {
        self.id = id; self.tty = tty; self.cwd = cwd; self.title = title; self.tabTitle = tabTitle
        self.window = window; self.tab = tab; self.split = split
    }
}

public enum IslandJumpMatch: Equatable, Sendable {
    case none, unique(IslandJumpCandidate), ambiguous([IslandJumpCandidate])
}

public enum IslandJumpMatcher {
    /// Treat recorded paths as data. Never resolve symlinks, inspect remote
    /// folders, or turn URL-like text or control characters into a destination.
    public static func localPath(_ path: String?) -> String? {
        guard let path, path.utf8.count <= 4096, path.hasPrefix("/"), !path.hasPrefix("//"),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return path
    }

    private static func exact(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, !a.isEmpty else { return false }
        return a.utf8.elementsEqual(b.utf8)
    }

    fileprivate static func canMatch(_ hint: IslandJumpHint, terminal: IslandJumpTerminal) -> Bool {
        guard hint.bundleID == terminal.rawValue else { return false }
        switch terminal {
        case .terminal:
            guard let tty = hint.tty, (10...32).contains(tty.utf8.count), tty.hasPrefix("/dev/ttys"),
                  tty.utf8.dropFirst(9).allSatisfy({ (48...57).contains($0) || (97...122).contains($0) })
            else { return false }
            return hint.ptyGeneration != nil
        case .iTerm:
            guard hint.iTermSessionGUID != nil, let tty = hint.tty,
                  tty.hasPrefix("/dev/tty"), tty.utf8.count <= 32 else { return false }
            let suffix = tty.utf8.dropFirst(8)
            return !suffix.isEmpty && suffix.allSatisfy {
                (48...57).contains($0) || (97...122).contains($0)
            }
        case .ghostty:
            return true
        }
    }

    public static func match(_ hint: IslandJumpHint, terminal: IslandJumpTerminal,
                             among candidates: [IslandJumpCandidate],
                             livePTYGeneration: IslandPTYGeneration? = nil) -> IslandJumpMatch {
        guard canMatch(hint,terminal:terminal),
              Set(candidates.map(\.id)).count == candidates.count,
              candidates.allSatisfy({ !$0.id.isEmpty }) else { return .none }
        switch terminal {
        case .terminal:
            guard let livePTYGeneration, livePTYGeneration == hint.ptyGeneration else { return .none }
            let matches = candidates.filter { exact($0.tty,hint.tty) }
            guard matches.count == 1, let match = matches.first else { return .none }
            return .unique(match)
        case .iTerm:
            guard let guid = hint.iTermSessionGUID else { return .none }
            let ids = candidates.compactMap { UUID(uuidString:$0.id) }
            guard ids.count == candidates.count, Set(ids).count == ids.count else { return .none }
            let matches = candidates.filter { exact($0.tty,hint.tty) }
            guard matches.count == 1, let only = matches.first,
                  UUID(uuidString:only.id) == guid else { return .none }
            return .unique(only)
        case .ghostty:
            guard let cwd = localPath(hint.cwd) else { return .none }
            var matches = candidates.filter { exact(localPath($0.cwd), cwd) }
            if matches.count > 1, let title = hint.terminalTitle, !title.isEmpty {
                let titled = matches.filter { exact($0.title, title) }
                if !titled.isEmpty { matches = titled }
            }
            guard let first = matches.first else { return .none }
            return matches.count == 1 ? .unique(first) : .ambiguous(matches)
        }
    }


}

@MainActor public protocol IslandJumpWorkspace: AnyObject {
    func runningApp(bundleID: String, matching process: IslandProcessIdentity) -> IslandJumpApp?
    func activate(_ app: IslandJumpApp) async -> Bool
    func activate(_ app: IslandJumpApp, whileCurrent: @MainActor () -> Bool) async -> Bool
    func livePTYGeneration(for path: String) -> IslandPTYGeneration?
}

public extension IslandJumpWorkspace {
    func livePTYGeneration(for path: String) -> IslandPTYGeneration? { nil }
    /// A workspace that can act later (the App's NSWorkspace fallback,
    /// DEV-162) must check the router's current intent before it does.
    func activate(_ app: IslandJumpApp, whileCurrent: @MainActor () -> Bool) async -> Bool { await activate(app) }
}

/// Deliberately absent in shipping builds until signed EXP-I4/I6 acceptance.
/// Implementations must recheck the running process/consent and address a
/// stable selection, rather than acting on a saved ordinal. Apple Terminal
/// implementations must prove the live matching TTY as part of readback.
@MainActor public protocol IslandPreciseJumpDriver: AnyObject {
    func verifiedAndConsented(_ app: IslandJumpApp, terminal: IslandJumpTerminal) -> Bool
    func candidates(_ app: IslandJumpApp, terminal: IslandJumpTerminal) async throws -> [IslandJumpCandidate]
    /// Call `willFocus` on the main actor after all preparation, immediately
    /// before dispatch. A false result forbids dispatch. There must be no
    /// suspension or executor hop between a true result and the send.
    func focus(_ candidate: IslandJumpCandidate, chosen: Bool, for hint: IslandJumpHint, in app: IslandJumpApp,
               terminal: IslandJumpTerminal, willFocus: @MainActor () -> Bool) async throws -> Bool
}

public struct IslandJumpChoice: Identifiable, Equatable, Sendable {
    public var id: String { candidate.id }
    public let candidate: IslandJumpCandidate
    fileprivate let hint: IslandJumpHint
    fileprivate let app: IslandJumpApp
}

public enum IslandJumpOutcome: Equatable, Sendable {
    case unavailable, activated, focused(IslandJumpCandidate), choose([IslandJumpChoice])
}

/// Own one router for the lifetime of the monitor. Drop remembered choices on
/// session end, removal or privacy reset. Nothing is persisted.
@MainActor public final class IslandJumpRouter {
    private let workspace: any IslandJumpWorkspace
    private let precise: (any IslandPreciseJumpDriver)?
    private var choices: [SessionKey: (hint: IslandJumpHint, app: IslandJumpApp, id: String)] = [:]

    public init(workspace: any IslandJumpWorkspace, precise: (any IslandPreciseJumpDriver)? = nil) {
        self.workspace = workspace; self.precise = precise
    }
    public func forget(_ session: SessionKey) { choices.removeValue(forKey: session) }
    public func forgetAll() { choices.removeAll() }

    public func jump(_ hint: IslandJumpHint, preciseOptIn: Bool,
                     choosing selection: IslandJumpChoice? = nil,
                     willChangeForeground: @MainActor (IslandJumpApp) -> Void = { _ in },
                     isCurrent: @MainActor () -> Bool = { true }) async -> IslandJumpOutcome {
        func stillCurrent() -> Bool { !Task.isCancelled && isCurrent() }
        guard stillCurrent(), let bundleID = hint.bundleID, !bundleID.isEmpty, let process = hint.process,
              let app = workspace.runningApp(bundleID:bundleID,matching:process), app.bundleID == bundleID,
              app.pid == process.pid, app.process == process else { return .unavailable }
        func willAct(validating targetIsCurrent: () -> Bool = { true }) -> Bool {
            func actionIsCurrent() -> Bool {
                stillCurrent() && workspace.runningApp(bundleID:bundleID,matching:process) == app
                    && targetIsCurrent()
            }
            guard actionIsCurrent() else { return false }
            willChangeForeground(app)
            // Even a synchronous notification may close the intent or
            // allow an independently changing target to go stale.
            return actionIsCurrent()
        }
        func activate() async -> IslandJumpOutcome {
            guard willAct(), await workspace.activate(app,whileCurrent:stillCurrent), stillCurrent() else { return .unavailable }
            return .activated
        }
        if let selection, selection.hint != hint || selection.app != app { return await activate() }
        let proposed = selection?.id
        guard preciseOptIn, let terminal = IslandJumpTerminal(rawValue: bundleID), let precise,
              IslandJumpMatcher.canMatch(hint,terminal:terminal) else { return await activate() }
        if terminal == .ghostty {
            let components = app.version.split(separator: ".")
            guard components.count >= 2, let major = Int(components[0]), let minor = Int(components[1]),
                  major > 1 || (major == 1 && minor >= 3) else { return await activate() }
        }
        // The native receiver reports a TTY name, not a lifetime token.
        // Verify it before addressing the receiver and as close as possible
        // to and after the action; this is not an atomic native handoff.
        func terminalPTYStillMatches() -> Bool {
            guard terminal == .terminal else { return true }
            guard let name = hint.tty, let original = hint.ptyGeneration else { return false }
            return workspace.livePTYGeneration(for:name) == original
        }
        guard terminalPTYStillMatches(), precise.verifiedAndConsented(app,terminal:terminal) else { return await activate() }
        do {
            let rows = try await precise.candidates(app, terminal: terminal)
            guard stillCurrent(), workspace.runningApp(bundleID:bundleID,matching:process) == app else { return .unavailable }
            let observed = terminal == .terminal ? hint.tty.flatMap(workspace.livePTYGeneration(for:)) : nil
            let target: IslandJumpCandidate, chosen: Bool
            switch IslandJumpMatcher.match(hint,terminal:terminal,among:rows,livePTYGeneration:observed) {
            case .none: return await activate()
            case .unique(let item):
                // The displayed chooser may have gone stale: never substitute a
                // different newly-unique split for the one the user clicked.
                guard proposed == nil || proposed == item.id else { return await activate() }
                target = item; chosen = proposed != nil
            case .ambiguous(let options):
                let old = choices[hint.session]
                let remembered = old?.hint == hint && old?.app == app ? old?.id : nil
                guard let id = proposed ?? remembered, let match = options.first(where: { $0.id == id }) else {
                    return .choose(options.map { IslandJumpChoice(candidate: $0, hint: hint, app: app) })
                }
                target = match; chosen = true
            }
            guard stillCurrent(), precise.verifiedAndConsented(app, terminal: terminal),
                  try await precise.focus(target, chosen: chosen, for: hint, in: app, terminal: terminal,
                                          willFocus: { willAct(validating:terminalPTYStillMatches) })
            else { return await activate() }
            guard await activate() == .activated else { return .unavailable }
            guard terminalPTYStillMatches() else { return .activated }
            if proposed != nil {
                if choices.count >= 512 && choices[hint.session] == nil { choices.removeAll() }
                choices[hint.session] = (hint, app, target.id)
            }
            return .focused(target)
        } catch { return await activate() }
    }
}
