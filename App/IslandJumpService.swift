import ADBridgeKit
import ADCore
import ADPrivacy
import AppKit

/// Uses the recorded identifier only; never discovers a terminal from its
/// display name, guesses a PID, launches an agent, or sends it input.
@MainActor private final class IslandRunningWorkspace: IslandJumpWorkspace {
    private func running(_ identifier: String) -> NSRunningApplication? {
        guard identifier.utf8.count <= 255, identifier.contains("."),
              identifier.utf8.allSatisfy({ byte in
                  (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                      || byte == 45 || byte == 46
              }) else { return nil }
        let exact = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            !$0.isTerminated && $0.bundleIdentifier == identifier && $0.activationPolicy != .prohibited
        }
        return exact.count == 1 ? exact.first : nil
    }

    func runningApp(bundleID: String) -> IslandJumpApp? {
        guard let app = running(bundleID), let launched = app.launchDate else { return nil }
        let info = app.bundleURL.flatMap(Bundle.init(url:))
        return .init(bundleID: bundleID, pid: app.processIdentifier, launched: launched,
                     build: info?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
                     version: info?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                     process: BridgeProcessIdentity.running(app.processIdentifier).map {
                         .init(pid:$0.pid,startedAtMicros:$0.startedAtMicros)
                     })
    }

    func activate(_ target: IslandJumpApp) async -> Bool {
        guard runningApp(bundleID:target.bundleID) == target,
              let app = running(target.bundleID), app.processIdentifier == target.pid,
              app.launchDate == target.launched else { return false }
        func confirmFront() async -> Bool {
            for _ in 0..<24 {
                if Task.isCancelled || app.isTerminated { return false }
                if let front = NSWorkspace.shared.frontmostApplication,
                   front.processIdentifier == target.pid, front.launchDate == target.launched { return true }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return false
        }
        // LaunchServices may start a replacement if a target quits between
        // checking its PID and opening a folder URL. Only activate this instance.
        guard !app.isTerminated, app.activate(options: []) else { return false }
        return await confirmFront()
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
