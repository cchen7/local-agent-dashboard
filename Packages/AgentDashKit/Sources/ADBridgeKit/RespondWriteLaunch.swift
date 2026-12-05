import Foundation

/// Text for a manual Terminal launch. Neither the App nor the helpers
/// run it on the user's behalf or put the hook in shared settings.
public enum RespondWriteLaunch {
    package static let hookSeconds = 75
    package static let reviewSeconds = 60

    package static func validSpool(_ url: URL) -> Bool {
        url.isFileURL && url.lastPathComponent == "island"
            && url.deletingLastPathComponent().lastPathComponent == ".agent-dashboard"
    }

    package static func quote(_ word: String) -> String {
        "'" + word.replacingOccurrences(of:"'",with:"'\"'\"'") + "'"
    }

    package static func settingsName(_ session: UUID) -> String {
        session.uuidString + ".settings.json"
    }

    public static func terminalCommand(helpers: URL, spool: URL, hostHome: URL) -> String? {
        guard validSpool(spool), helpers.isFileURL, hostHome.isFileURL && hostHome.path != "/" else { return nil }
        let session = UUID()
        let cli = hostHome.appendingPathComponent(".local/share/claude/versions/" + RespondClientIdentity.claudeVersion).path
        let tool = helpers.appendingPathComponent("adb-hooks").path
        let config = spool.appendingPathComponent("respond-invocations/" + settingsName(session)).path
        let preparation = [tool,"prepare-respond","--spool",spool.path,"--cli",cli,"--session",session.uuidString.lowercased()]
        let launch = [cli,"--session-id",session.uuidString.lowercased(),"--settings",config]
        // This replaces the new launcher shell, not the user's existing shell.
        return "/bin/sh -c " + quote(preparation.map(quote).joined(separator:" ") + " && exec " + launch.map(quote).joined(separator:" "))
    }
}
