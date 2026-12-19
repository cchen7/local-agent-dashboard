import Darwin
import Foundation
import Testing
@testable import ADBridgeKit
@testable import ADHooksKit

// DEV-161: the App runs the same installer through exact-path roots.

private func home() throws -> URL {
    let u = URL(fileURLWithPath:"/private/tmp",isDirectory:true).appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:u,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    return u
}
private func helpers(_ root: URL) throws -> URL {
    let helpers = root.appendingPathComponent("Test.app/Contents/Helpers")
    try FileManager.default.createDirectory(at:helpers,withIntermediateDirectories:true)
    for name in ["adb-hook","adb-hooks"] {
        let url = helpers.appendingPathComponent(name); try Data("fixture".utf8).write(to:url); chmod(url.path,0o700)
    }
    return helpers
}
private func folder(_ root: URL, _ name: String, mode: Int = 0o700) throws {
    try FileManager.default.createDirectory(at:root.appendingPathComponent(name),withIntermediateDirectories:false,
                                            attributes:[.posixPermissions:mode])
}

@Test("DEV-161: exact-path roots install and restore exactly, interchangeably with the CLI's roots")
func selectedRootsMatchTheCommandLine() throws {
    let root = try home(); defer { try? FileManager.default.removeItem(at:root) }
    let bin = try helpers(root)
    try folder(root,".claude",mode:0o755); try folder(root,".agent-dashboard")
    let file = root.appendingPathComponent(".claude/settings.json"), original = Data("{\n  \"model\": \"x\"\n}\n".utf8)
    try original.write(to:file)
    let app = BridgeInstaller(roots:.selected(home:root),helpersDirectory:bin)
    let cli = BridgeInstaller(home:root,helpersDirectory:bin)
    // App installs, the CLI sees it and uninstalls; then the reverse.
    try app.apply(app.plan(.install,agent:.claude))
    #expect(cli.status().agents.first(where:{ $0.agent == .claude })?.state == .installed)
    #expect(app.status().agents.map(\.state) == cli.status().agents.map(\.state))
    try cli.apply(cli.plan(.uninstall,agent:.claude))
    #expect(try Data(contentsOf:file) == original)
    try cli.apply(cli.plan(.install,agent:.claude))
    try app.apply(app.plan(.uninstall,agent:.claude))
    #expect(try Data(contentsOf:file) == original)
    #expect(app.status().agents.first(where:{ $0.agent == .claude })?.state == .notInstalled)
}

@Test("DEV-161: exact-path roots never create ~/.agent-dashboard and change nothing without it")
func selectedRootsRequireTheDashboardFolder() throws {
    let root = try home(); defer { try? FileManager.default.removeItem(at:root) }
    let bin = try helpers(root)
    try folder(root,".claude")
    let file = root.appendingPathComponent(".claude/settings.json"), original = Data("{}\n".utf8)
    try original.write(to:file)
    let app = BridgeInstaller(roots:.selected(home:root),helpersDirectory:bin)
    let plan = try app.plan(.install,agent:.claude)
    #expect(throws:BridgeFailure.absent) { try app.apply(plan) }
    #expect(!FileManager.default.fileExists(atPath:root.appendingPathComponent(".agent-dashboard").path))
    #expect(try Data(contentsOf:file) == original)
}

@Test("DEV-161: exact-path roots refuse a symlinked folder and a path through a symlinked ancestor")
func selectedRootsRefuseSymlinks() throws {
    let root = try home(); defer { try? FileManager.default.removeItem(at:root) }
    let bin = try helpers(root), fm = FileManager.default
    try folder(root,".agent-dashboard")
    try folder(root,"elsewhere")
    try fm.createSymbolicLink(at:root.appendingPathComponent(".claude"),withDestinationURL:root.appendingPathComponent("elsewhere"))
    let app = BridgeInstaller(roots:.selected(home:root),helpersDirectory:bin)
    #expect(throws:BridgeFailure.unsafeFile) { try app.plan(.install,agent:.claude) }
    try fm.removeItem(at:root.appendingPathComponent(".claude")); try folder(root,".claude")
    // A home path that is itself a symlink is refused before any folder opens.
    let alias = try home(); defer { try? fm.removeItem(at:alias) }
    let linkedHome = alias.appendingPathComponent("home")
    try fm.createSymbolicLink(at:linkedHome,withDestinationURL:root)
    let linked = BridgeInstaller(roots:.selected(home:linkedHome),helpersDirectory:bin)
    #expect(throws:BridgeFailure.unsafeFile) { try linked.plan(.install,agent:.claude) }
    // The same home reached through a symlinked ancestor: the opened path is
    // not the expected one.
    let parent = alias.appendingPathComponent("parent")
    try fm.createSymbolicLink(at:parent,withDestinationURL:root.deletingLastPathComponent())
    let through = BridgeInstaller(roots:.selected(home:parent.appendingPathComponent(root.lastPathComponent)),
                                  helpersDirectory:bin)
    #expect(throws:BridgeFailure.changed) { try through.plan(.install,agent:.claude) }
}

@Test("DEV-161: an unreadable folder is reported as refused access")
func selectedRootsReportRefusedAccess() throws {
    let root = try home(); defer {
        chmod(root.appendingPathComponent(".agent-dashboard").path,0o700)
        try? FileManager.default.removeItem(at:root)
    }
    let bin = try helpers(root)
    try folder(root,".claude"); try folder(root,".agent-dashboard")
    let app = BridgeInstaller(roots:.selected(home:root),helpersDirectory:bin)
    let plan = try app.plan(.install,agent:.claude)
    chmod(root.appendingPathComponent(".agent-dashboard").path,0o000)
    #expect(throws:BridgeFailure.denied) { try app.apply(plan) }
}

@Test("DEV-161: the structured preview lists exactly the summary's changes")
func planChangesMatchSummary() throws {
    let root = try home(); defer { try? FileManager.default.removeItem(at:root) }
    let bin = try helpers(root)
    try folder(root,".codex"); try folder(root,".agent-dashboard")
    let app = BridgeInstaller(roots:.selected(home:root),helpersDirectory:bin)
    let install = try app.plan(.install,agent:.codex)
    #expect(install.action == .install && install.changed && !install.backupMissing)
    #expect(install.changes.filter { if case .link = $0 { true } else { false } }.count == 2)
    #expect(install.changes.contains(.createFile))
    let events = install.changes.compactMap { change -> String? in
        if case let .callback(event,_,adding) = change, adding { event } else { nil }
    }
    #expect(events == BridgeAgent.codex.callbacks)
    // Header plus one line per change; no content beyond the owned entries.
    #expect(install.summary.split(separator:"\n").count == 1 + install.changes.count)
    try app.apply(install)
    let again = try app.plan(.install,agent:.codex)
    #expect(!again.changed && again.changes.isEmpty && again.summary.hasSuffix("No change."))
    #expect(BridgeInstallRoots.written(by:[.codex]) == [.dashboard,.codex])
    #expect(BridgeInstallRoots.written(by:[.codex,.claude,.codex]) == [.dashboard,.codex,.claude])
}

@Test("DEV-161: exact-path roots refuse a group- or world-writable home, as the CLI does")
func selectedRootsCheckTheHomeFolder() throws {
    let root = try home(); defer { chmod(root.path,0o700); try? FileManager.default.removeItem(at:root) }
    let bin = try helpers(root)
    try folder(root,".claude"); try folder(root,".agent-dashboard")
    let app = BridgeInstaller(roots:.selected(home:root),helpersDirectory:bin)
    let cli = BridgeInstaller(home:root,helpersDirectory:bin)
    _ = try app.plan(.install,agent:.claude)
    chmod(root.path,0o775)
    #expect(throws:BridgeFailure.unsafeFile) { try cli.plan(.install,agent:.claude) }
    #expect(throws:BridgeFailure.unsafeFile) { try app.plan(.install,agent:.claude) }
}

@Test("DEV-164: a translocated copy or one on a read-only volume is not a place for stable links")
func transientAppLocations() throws {
    let root = try home(); defer { try? FileManager.default.removeItem(at:root) }
    let app = try helpers(root).deletingLastPathComponent().deletingLastPathComponent()
    // A notarized disk image is mounted read-only and is not translocated.
    #expect(BridgeInstaller.isTransientLocation(URL(fileURLWithPath:"/Volumes/Agent Dashboard/AgentDashboard.app"),
                                                volumeIsReadOnly:{ _ in true }))
    #expect(BridgeInstaller.isTransientLocation(
        URL(fileURLWithPath:"/private/var/folders/xy/abc/T/AppTranslocation/5B0A/d/AgentDashboard.app"),
        volumeIsReadOnly:{ _ in false }))
    #expect(!BridgeInstaller.isTransientLocation(app,volumeIsReadOnly:{ _ in false }))
    // The real check reads the volume of a writable folder as not read-only.
    #expect(!BridgeInstaller.isTransientLocation(app))
}
