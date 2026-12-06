import CryptoKit
import Foundation

/// One explicit session declaration for a verified Codex CLI build. This
/// builder neither finds nor trusts existing hooks, and it does not read or
/// write Codex settings.
package struct CodexShellRegistration: Sendable {
    /// Homebrew Codex CLI builds that passed the reminder qualification
    /// (docs/reports/M6-CODEX-CLI-PERMISSION-FALLBACK.md): the declaration's
    /// trust hash, the callback fields, native fallback after empty output and
    /// after a timeout, the direct-parent binding, and coexistence with trusted
    /// `hooks.json` entries. Add a build only after repeating that check on its
    /// exact signed binary.
    package static let verifiedBuilds: [(version: String, cdhash: String)] = [
        ("0.173.0","7276e4c63cee1ed08136769b0762924dd20f0c8b"),
        ("0.174.0","210255e0490ae2adec1210cf3c40fb558e0ef5e7"),
    ]
    private static let key = "/<session-flags>/config.toml:permission_request:0:0"
    private static let message = "Showing a local reminder"
    package let configOverride: String
    package let trustedHash: String
    /// Homebrew's stable link. Its target changes on upgrade; the signed
    /// image behind it must still be one of the verified builds.
    package static let executablePath = "/opt/homebrew/bin/codex"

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
        // The verified builds fingerprint the normalized TOML declaration via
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
    /// For Settings text, e.g. "0.173.0, 0.174.0".
    public static var verifiedVersions: String {
        CodexShellRegistration.verifiedBuilds.map(\.version).joined(separator:", ")
    }

    /// The reminder launch, or a plain Codex launch when its preparation fails
    /// (for example after an upgrade to a build not yet verified). Codex then
    /// runs with the user's own settings and no reminder callback.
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
            + "; echo " + RespondWriteLaunch.quote(fallbackNotice) + " >&2; exec " + RespondWriteLaunch.quote(cli.path)
        return "/bin/sh -c " + RespondWriteLaunch.quote(body)
    }

    package static let fallbackNotice = "Starting Codex without Agent Dashboard reminders."
}
