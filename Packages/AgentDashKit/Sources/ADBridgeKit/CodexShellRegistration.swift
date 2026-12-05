import CryptoKit
import Foundation

/// One explicit 0.173.0 session declaration. This builder neither finds
/// nor trusts existing hooks, and it does not read or write Codex settings.
package struct CodexShellRegistration: Sendable {
    package static let version = "0.173.0"
    private static let key = "/<session-flags>/config.toml:permission_request:0:0"
    private static let message = "Showing a local reminder"
    package let configOverride: String
    package let trustedHash: String
    package static let executablePath = "/opt/homebrew/Caskroom/codex/0.173.0/bin/codex"

    private struct Hook: Encodable {
        let type = "command"
        let async = false
        let statusMessage = CodexShellRegistration.message
        let command: String
        let timeout: Int
    }

    private struct Identity: Encodable {
        let event_name = "permission_request"
        let matcher = "Bash"
        let hooks: [Hook]
    }

    package init?(helper: URL, spool: URL, permit: UUID) {
        guard helper.isFileURL, helper.path.hasSuffix(".app/Contents/Helpers/adb-hook"),
              RespondWriteLaunch.validSpool(spool),
              Self.fixedPath(helper.path), Self.fixedPath(spool.path) else { return nil }
        let command = "exec " + [helper.path,"--notify-codex-shell",spool.path,permit.uuidString]
            .map(RespondWriteLaunch.quote).joined(separator:" ")
        let hook = Hook(command:command, timeout:4)
        // Codex 0.173.0 fingerprints its normalized TOML declaration via
        // sorted compact JSON. This covers the one handler we generated.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.withoutEscapingSlashes]
        guard let json = try? encoder.encode(Identity(hooks:[hook])),
              let commandLiteral = try? encoder.encode(hook.command),
              let messageLiteral = try? encoder.encode(hook.statusMessage)
        else { return nil }
        let digest = "sha256:" + SHA256.hash(data:json).map { String(format:"%02x",$0) }.joined()
        trustedHash = digest
        let path = String(decoding:commandLiteral,as:UTF8.self)
        let status = String(decoding:messageLiteral,as:UTF8.self)
        configOverride = """
            hooks={PermissionRequest=[{matcher="Bash",hooks=[{type="command",command=\(path),timeout=\(hook.timeout),statusMessage=\(status)}]}],state={"\(Self.key)"={trusted_hash="\(digest)"}}}
            """
    }

    private static func fixedPath(_ path: String) -> Bool {
        // The pinned client substitutes environment references in hook
        // commands. A path containing one is not an immutable literal.
        path.hasPrefix("/") && path.utf8.count <= 4096 && !path.contains("${")
            && path.unicodeScalars.allSatisfy {
                switch $0.properties.generalCategory {
                case .control,.format,.lineSeparator,.paragraphSeparator: false
                default: true
                }
            }
    }

    /// Keep this invocation standalone without changing the user's
    /// native approval, review or sandbox policies.
    package func launchArguments(executable: URL) -> [String] {
        [executable.path,"--no-daemon","-c",configOverride]
    }

}

public enum CodexShellLaunch {
    public static func terminalCommand(helpers: URL, spool: URL) -> String? {
        guard helpers.isFileURL else { return nil }
        let permit = UUID()
        guard let registration = CodexShellRegistration(helper:helpers.appendingPathComponent("adb-hook"),spool:spool,
                                                        permit:permit) else { return nil }
        let cli = URL(fileURLWithPath:CodexShellRegistration.executablePath)
        let preparation = [helpers.appendingPathComponent("adb-hooks").path,"prepare-codex-notice",
                           "--spool",spool.path,"--cli",cli.path,"--permit",permit.uuidString]
        let body = preparation.map(RespondWriteLaunch.quote).joined(separator:" ") + " && exec "
            + registration.launchArguments(executable:cli).map(RespondWriteLaunch.quote).joined(separator:" ")
        return "/bin/sh -c " + RespondWriteLaunch.quote(body)
    }
}
