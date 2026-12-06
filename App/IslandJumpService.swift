import ADBridgeKit
import ADCore
import ADPrivacy
import AppKit
import os

/// Uses the recorded identifier only; never discovers a terminal from its
/// display name, guesses a PID, launches an agent, or sends it input.
@MainActor private final class IslandRunningWorkspace: IslandJumpWorkspace {
    private func running(_ identifier: String, matching process: IslandProcessIdentity) -> NSRunningApplication? {
        guard identifier.utf8.count <= 255, identifier.contains("."),
              identifier.utf8.allSatisfy({ byte in
                  (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                      || byte == 45 || byte == 46
              }), let app = NSRunningApplication(processIdentifier:process.pid),
              !app.isTerminated, app.bundleIdentifier == identifier, app.activationPolicy != .prohibited else {
            IslandJumpService.trace("application unavailable")
            return nil
        }
        guard let stamp = BridgeProcessIdentity.running(process.pid),
              stamp.startedAtMicros == process.startedAtMicros else {
            IslandJumpService.trace("process identity unavailable or changed")
            return nil
        }
        return app
    }

    func livePTYGeneration(for path: String) -> IslandPTYGeneration? {
        BridgePTYGeneration.readOwnedNode(path).map {
            .init(fileSystemDevice:$0.fileSystemDevice,terminalDevice:$0.terminalDevice,inode:$0.inode)
        }
    }

    func runningApp(bundleID: String, matching process: IslandProcessIdentity) -> IslandJumpApp? {
        guard let app = running(bundleID,matching:process) else { return nil }
        // AppKit doesn't always supply launchDate for a separately started
        // terminal. Derive it from the exact kernel stamp we just verified.
        let launched = Date(timeIntervalSince1970:Double(process.startedAtMicros) / 1_000_000)
        let info = app.bundleURL.flatMap(Bundle.init(url:))
        return .init(bundleID: bundleID, pid: app.processIdentifier, launched: launched,
                     build: info?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
                     version: info?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                     process: process)
    }

    func activate(_ target: IslandJumpApp) async -> Bool {
        await activate(target,whileCurrent:{ !Task.isCancelled })
    }

    func activate(_ target: IslandJumpApp, whileCurrent: @MainActor () -> Bool) async -> Bool {
        guard let process = target.process, runningApp(bundleID:target.bundleID,matching:process) == target,
              let app = running(target.bundleID,matching:process), app.processIdentifier == target.pid else { return false }
        func confirmFront(_ steps: Int) async -> Bool {
            for _ in 0..<steps {
                if Task.isCancelled || app.isTerminated { return false }
                if let front = NSWorkspace.shared.frontmostApplication,
                   front.processIdentifier == target.pid, front.bundleIdentifier == target.bundleID,
                   running(target.bundleID,matching:process) != nil { return true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return false
        }
        // Activation is a request (cooperative activation), and the Island's
        // non-activating panel never makes this App active, so macOS can
        // decline it (observed: requested=false) or finish it only after a
        // Space switch. Ask the instance first; when that is declined or not
        // confirmed, let NSWorkspace perform the cooperative activation.
        let started = ContinuousClock.now
        for attempt in 1...2 {
            // LaunchServices would start a replacement for a target that has
            // quit. Only proceed while this exact instance is still running.
            guard !Task.isCancelled, whileCurrent(), !app.isTerminated,
                  running(target.bundleID,matching:process)?.processIdentifier == target.pid else { return false }
            var failed = false
            let requested: Bool
            if attempt == 1 { requested = app.activate(from:.current,options:[]) }
            else { (requested,failed) = await Self.openRunning(app,pid:target.pid) }
            // A declined request returns at once; fall back without waiting.
            let focused = requested ? await confirmFront(attempt == 1 ? 20 : 40) : false
            let elapsed = Int((ContinuousClock.now - started) / .milliseconds(1))
            Self.log.notice("jump activation attempt=\(attempt,privacy:.public) requested=\(requested,privacy:.public) error=\(failed,privacy:.public) focused=\(focused,privacy:.public) ms=\(elapsed,privacy:.public)")
            IslandJumpService.trace(focused ? "focus confirmed" : requested ? "focus not confirmed" : "activation declined")
            if focused { return true }
        }
        return false
    }
    /// Open the running app through NSWorkspace, which handles cooperative
    /// activation. Like clicking its Dock icon (owner-approved, DEV-162), the
    /// system also sends the app its reopen event, and LaunchServices picks
    /// the instance. Success only if the verified instance answered.
    private static func openRunning(_ app: NSRunningApplication, pid: pid_t) async -> (opened: Bool, failed: Bool) {
        guard let url = app.bundleURL else { return (false,true) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true; configuration.createsNewApplicationInstance = false
        configuration.addsToRecentItems = false; configuration.promptsUserIfNeeded = false
        let opened: (pid: pid_t?, failed: Bool) = await withCheckedContinuation { done in
            NSWorkspace.shared.openApplication(at:url,configuration:configuration) { running, error in
                done.resume(returning:(running?.processIdentifier,error != nil))
            }
        }
        return (opened.pid == pid,opened.failed)
    }
    /// Counts and outcome codes only: no app, path or session content.
    private static let log = Logger(subsystem:Bundle.main.bundleIdentifier ?? "AgentDashboard",category:"island-jump")
}

@MainActor final class IslandJumpService {
    private let router: IslandJumpRouter
    let offersPreciseGhostty: Bool

    init(workspace: (any IslandJumpWorkspace)? = nil, precise: (any IslandPreciseJumpDriver)? = nil) {
        offersPreciseGhostty = precise != nil
        router = .init(workspace:workspace ?? IslandRunningWorkspace(),precise:precise)
    }

    static func forBuild() -> IslandJumpService {
        #if AGENTDASH_SYNTHETIC_ONLY
        if ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_PRECISE_JUMP"] == "1" {
            let fixture = SyntheticIslandJump()
            return .init(workspace:fixture,precise:fixture)
        }
        #endif
        return .init()
    }

    func jump(_ hint: IslandJumpHint, preciseOptIn: Bool = false,
              choosing choice: IslandJumpChoice? = nil,
              willChangeForeground: @MainActor (IslandJumpApp) -> Void,
              isCurrent: @MainActor () -> Bool) async -> IslandJumpOutcome {
        await router.jump(hint,preciseOptIn:preciseOptIn,choosing:choice,
                          willChangeForeground:willChangeForeground,isCurrent:isCurrent)
    }
    func forget(_ session: SessionKey) { router.forget(session) }
    func forgetAll() { router.forgetAll() }

    /// Turn banners activate the recorded instance, with the same NSWorkspace
    /// fallback (DEV-162). They do not enumerate or select its tabs even when
    /// precise Jump is available.
    func activateBannerTerminal(_ terminal: IslandTerminalRecord, whileCurrent: @MainActor () -> Bool) async -> Bool {
        let workspace = IslandRunningWorkspace()
        guard let bundle = terminal.bundleID, let process = terminal.process,
              let app = workspace.runningApp(bundleID:bundle,matching:process) else { return false }
        return await workspace.activate(app,whileCurrent:whileCurrent)
    }

    static func trace(_ outcome: String) {
        #if AGENTDASH_SYNTHETIC_ONLY
        guard ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_METRICS"] == "1" else { return }
        FileHandle.standardOutput.write(Data("synthetic-island-jump: \(outcome)\n".utf8))
        #endif
    }

    static func isSameProcess(_ process: IslandProcessIdentity) -> Bool {
        BridgeProcessIdentity.running(process.pid)?.startedAtMicros == process.startedAtMicros
    }

    static func isFrontmost(_ terminal: IslandTerminalRecord) -> Bool {
        matches(NSWorkspace.shared.frontmostApplication,bundleID:terminal.bundleID,process:terminal.process)
    }

    static func matches(_ app: NSRunningApplication?, bundleID: String?, process: IslandProcessIdentity?) -> Bool {
        guard let app, let process, let bundleID, !app.isTerminated,
              app.processIdentifier == process.pid, app.bundleIdentifier == bundleID,
              let evidence = BridgeProcessIdentity.running(process.pid) else { return false }
        return evidence.startedAtMicros == process.startedAtMicros && evidence.pid == process.pid
    }

    /// Chooser and toast strings are presentation, never source selectors. Mask
    /// before limiting so a credential split at a display boundary stays masked.
    static func displayTitle(_ candidate: IslandJumpCandidate) -> String? {
        guard let source = candidate.tabTitle ?? candidate.title, !source.isEmpty else { return nil }
        return String(SecretMasker.mask(source).split(whereSeparator: \.isNewline).first?.prefix(120) ?? "")
    }
}

#if AGENTDASH_SYNTHETIC_ONLY
/// Only responds to the synthetic stamp. It cannot activate a real process or
/// communicate with a terminal, even if a fixture supplies a real bundle ID.
@MainActor private final class SyntheticIslandJump: IslandJumpWorkspace, IslandPreciseJumpDriver {
    private let identity = IslandProcessIdentity(pid:4242,startedAtMicros:1_234_567)
    private let bundle = IslandJumpTerminal.ghostty.rawValue

    func runningApp(bundleID: String, matching process: IslandProcessIdentity) -> IslandJumpApp? {
        guard bundleID == bundle, process == identity else { return nil }
        return .init(bundleID:bundle,pid:identity.pid,launched:Date(timeIntervalSince1970:1),
                     build:"SyntheticQA",version:"1.4.0",process:identity)
    }
    func activate(_ app: IslandJumpApp) async -> Bool {
        guard app.process == identity, app.bundleID == bundle else { return false }
        IslandJumpService.trace("fixture app-level jump")
        return true
    }
    func verifiedAndConsented(_ app: IslandJumpApp, terminal: IslandJumpTerminal) -> Bool {
        terminal == .ghostty && app.process == identity && app.bundleID == bundle
    }
    func candidates(_ app: IslandJumpApp, terminal: IslandJumpTerminal) async throws -> [IslandJumpCandidate] {
        guard verifiedAndConsented(app,terminal:terminal) else { return [] }
        return [
            .init(id:"fixture-one",cwd:"/example/island-demo",tabTitle:"API_KEY=synthetic-fixture-key",window:1,tab:1,split:1),
            .init(id:"fixture-two",cwd:"/example/island-demo",tabTitle:"Synthetic review",window:1,tab:2,split:1)
        ]
    }
    func focus(_ candidate: IslandJumpCandidate, chosen: Bool, for hint: IslandJumpHint, in app: IslandJumpApp,
               terminal: IslandJumpTerminal, willFocus: @MainActor () -> Bool) async throws -> Bool {
        guard chosen, verifiedAndConsented(app,terminal:terminal), hint.process == identity,
              candidate.id == "fixture-one" || candidate.id == "fixture-two",
              willFocus() else { return false }
        IslandJumpService.trace(candidate.id == "fixture-two" ? "fixture chose second surface" : "fixture chose first surface")
        return true
    }
}
#endif
