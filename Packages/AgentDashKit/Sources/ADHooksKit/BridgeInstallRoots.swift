#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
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
    /// ownership, mode and no-symlink checks. Access comes from the folder's
    /// user grant (the caller starts it) or, for reading an agent folder,
    /// the App's read-only exception. Nothing is created at this level.
    public static func selected(home: URL) -> Self {
        .init(home:home) { folder, _ in
            let url = home.appendingPathComponent(folder.rawValue,isDirectory:true)
            return try BridgeDirectory.selected(url,expectedPath:url.path,privateMode:folder == .dashboard)
        }
    }

    /// The folders an install or uninstall of `agent` writes to.
    public static func written(by agent: BridgeAgent) -> [Folder] { [.dashboard, Folder(agent)] }
}
