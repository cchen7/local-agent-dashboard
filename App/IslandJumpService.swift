import ADBridgeKit
import ADCore
import ADPrivacy
import AppKit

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
        func confirmFront() async -> Bool {
            for _ in 0..<24 {
                if Task.isCancelled || app.isTerminated { return false }
                if let front = NSWorkspace.shared.frontmostApplication,
                   front.processIdentifier == target.pid, front.bundleIdentifier == target.bundleID,
                   running(target.bundleID,matching:process) != nil { return true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return false
        }
        // LaunchServices may start a replacement if a target quits between
        // checking its PID and opening a folder URL. Only activate this instance.
        guard !Task.isCancelled, whileCurrent(), !app.isTerminated, app.activate(options: []) else {
            IslandJumpService.trace("activation declined")
            return false
        }
        let focused = await confirmFront()
        IslandJumpService.trace(focused ? "focus confirmed" : "focus not confirmed")
        return focused
    }
}

@MainActor final class IslandJumpService {
    private let router: IslandJumpRouter
    init(precise: (any IslandPreciseJumpDriver)? = nil) {
        router = .init(workspace: IslandRunningWorkspace(), precise: precise)
    }
    func jump(_ hint: IslandJumpHint, preciseOptIn: Bool = false,
              choosing choice: IslandJumpChoice? = nil) async -> IslandJumpOutcome {
        await router.jump(hint, preciseOptIn: preciseOptIn, choosing: choice)
    }
    func forget(_ session: SessionKey) { router.forget(session) }
    func forgetAll() { router.forgetAll() }

    /// Failure banners only activate the recorded instance. They do not
    /// enumerate or select its tabs even when precise Jump is available.
    func activateFailedTerminal(_ terminal: IslandTerminalRecord, whileCurrent: @MainActor () -> Bool) async -> Bool {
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

    static func isFrontmost(_ terminal: IslandTerminalRecord) -> Bool {
        guard let expected = terminal.process, let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == terminal.bundleID,
              let evidence = BridgeProcessIdentity.running(app.processIdentifier) else { return false }
        return expected.startedAtMicros == evidence.startedAtMicros && expected.pid == evidence.pid
    }

    /// Chooser and toast strings are presentation, never source selectors. Mask
    /// before limiting so a credential split at a display boundary stays masked.
    static func displayTitle(_ candidate: IslandJumpCandidate) -> String? {
        guard let source = candidate.tabTitle ?? candidate.title, !source.isEmpty else { return nil }
        return String(SecretMasker.mask(source).split(whereSeparator: \.isNewline).first?.prefix(120) ?? "")
    }
}
