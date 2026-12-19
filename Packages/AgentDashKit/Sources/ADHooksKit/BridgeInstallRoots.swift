#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
import Darwin
import Foundation

/// How the installer reaches the user's top-level folders (DEV-161).
public struct BridgeInstallRoots: Sendable {
    public enum Folder: String, CaseIterable, Sendable {
        case claude = ".claude", copilot = ".copilot", codex = ".codex", dashboard = ".agent-dashboard"
        public init(_ agent: BridgeAgent) {
            switch agent { case .claude: self = .claude; case .copilot: self = .copilot; case .codex: self = .codex }
        }
    }
    let home: URL
    let open: @Sendable (Folder, _ create: Bool) throws -> BridgeDirectory

    /// The user-run installer: walk from `/` without following a symlink.
    /// Only `~/.agent-dashboard` is ever created, and only for an install.
    public static func walking(home: URL) -> Self {
        .init(home:home) { folder, create in
            try BridgeDirectory.anchor(home).child(folder.rawValue,create:create && folder == .dashboard,
                                                   privateMode:folder == .dashboard)
        }
    }

    /// The sandboxed App: open each folder at its exact path, with the same
    /// ownership, mode and no-symlink checks, including the home folder's
    /// own owner and mode as the CLI's walk checks them. Access comes from
    /// the folder's user grant (the caller starts it) or, for reading an
    /// agent folder, the App's read-only exception. Nothing is created here.
    public static func selected(home: URL) -> Self {
        .init(home:home) { folder, _ in
            // Metadata is readable under the App Sandbox (checked with the
            // App's entitlements); another local user must not control home.
            var info = stat()
            guard home.isFileURL, lstat(home.path,&info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  info.st_uid == getuid(), info.st_mode & 0o022 == 0 else { throw BridgeFailure.unsafeFile }
            let url = home.appendingPathComponent(folder.rawValue,isDirectory:true)
            return try BridgeDirectory.selected(url,expectedPath:url.path,privateMode:folder == .dashboard)
        }
    }

    /// The folders an install or uninstall of `agents` writes to, each once.
    public static func written(by agents: [BridgeAgent]) -> [Folder] {
        var seen = Set<Folder>()
        return ([.dashboard] + agents.map(Folder.init)).filter { seen.insert($0).inserted }
    }
}
