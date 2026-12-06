#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
import Darwin
import Foundation

do {
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { throw BridgeFailure.notBundled }
    exit(try run(home: FileManager.default.homeDirectoryForCurrentUser, helpersDirectory: executable.deletingLastPathComponent(),
                 arguments: Array(CommandLine.arguments.dropFirst())))
} catch {
    let reason: String
    switch error as? BridgeFailure {
    case .absent: reason="The personal agent profile or spool does not exist."
    case .unsafeFile,.unowned,.invalidPath: reason="Unsafe path, permissions, or existing entry; no conflicting file was overwritten."
    // An uninstall can be refused after it withdrew its receipt, so keep the backup advice.
    case .denied: reason="Permission was refused; inspect status and the private backup before retrying."
    case .changed: reason="The configuration changed. Inspect it before retrying."
    case .notBundled: reason="Run the installer from AgentDashboard.app/Contents/Helpers."
    default: reason="Could not complete the operation; inspect status and the private backup before retrying."
    }
    FileHandle.standardError.write(Data(("adb-hooks: "+reason+"\n").utf8)); exit(1)
}
