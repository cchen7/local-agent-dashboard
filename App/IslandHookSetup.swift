import ADBridgeKit
import ADHooksKit
import AppKit
import Foundation
import Observation

/// DEV-161: install, update and uninstall the Connected hooks from Settings.
/// The App runs the installer library in-process (never a child process),
/// only after the user reviews an exact preview and confirms, and only in
/// folders the user granted in a system panel. The user-run `adb-hooks`
/// stays available and shares the same receipts and backups.
@MainActor @Observable final class IslandHookSetup {
    typealias Folder = BridgeInstallRoots.Folder
    typealias Action = BridgeInstaller.Action

    enum Problem: Equatable {
        /// A link, unsafe permissions, an unsupported file or an entry
        /// Agent Dashboard did not install.
        case unsafe
        case changed
        /// An earlier uninstall stopped after withdrawing its receipt;
        /// only Uninstall can finish it.
        case unfinished
        case access
        case moved
        case other
    }
    struct AccessRequest: Identifiable {
        let id = UUID()
        let action: Action
        let agents: [BridgeAgent]
        var folders: [Folder]
    }
    struct Preview: Identifiable {
        let id = UUID()
        let action: Action
        let plans: [BridgeInstaller.Plan]
        let skipped: [BridgeAgent]
    }
    struct Outcome: Identifiable {
        let id = UUID()
        let action: Action
        let agents: [BridgeAgent]
        /// Set when the failure came after writing started.
        let problem: Problem?
        let partial: Bool
    }
    enum Sheet: Identifiable {
        case access(AccessRequest), preview(Preview), outcome(Outcome)
        var id: UUID {
            switch self { case let .access(r): r.id; case let .preview(p): p.id; case let .outcome(o): o.id }
        }
    }

    var sheet: Sheet?
    private(set) var working = false
    /// Live installer status while `~/.agent-dashboard` is granted.
    private(set) var rows: [BridgeAgent:BridgeInstallRow]?
    private(set) var found: Set<BridgeAgent> = []
    private(set) var createFailed = false
    @ObservationIgnored private let prefix: String?
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private let integration: IslandIntegration

    init(prefix: String?, integration: IslandIntegration) {
        self.prefix = prefix; self.integration = integration
    }

    private var host: URL? { integration.hostHome }
    private nonisolated static var helpers: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers",isDirectory:true) }
    /// Links into a translocated copy or a mounted disk image would break (DEV-164).
    private static var transientLocation: Bool { BridgeInstaller.isTransientLocation(Bundle.main.bundleURL) }

    // MARK: Grants

    private func key(_ folder: Folder) -> String? { prefix.map { $0 + "island.folderGrant" + folder.rawValue } }
    private func bookmark(_ folder: Folder) -> Data? { key(folder).flatMap { UserDefaults.standard.data(forKey:$0) } }
    func hasGrant(_ folder: Folder) -> Bool { bookmark(folder) != nil }
    /// The saved grants for the folders an action on `agents` writes to.
    private func savedGrants(for agents: [BridgeAgent]) -> [Folder:Data] {
        Dictionary(uniqueKeysWithValues:BridgeInstallRoots.written(by:agents).compactMap { folder in
            bookmark(folder).map { (folder,$0) }
        })
    }
    private func forget(_ folder: Folder) { if let key = key(folder) { UserDefaults.standard.removeObject(forKey:key) } }
    private func remember(_ url: URL, as folder: Folder) throws {
        guard let key = key(folder) else { throw BridgeFailure.invalidPath }
        let data = try url.bookmarkData(options:.withSecurityScope,includingResourceValuesForKeys:nil,relativeTo:nil)
        UserDefaults.standard.set(data,forKey:key)
    }

    /// One system panel, opened inside the expected folder so Open confirms it.
    func requestAccess(_ folder: Folder) {
        guard let host, case .access(var request)? = sheet else { return }
        let target = host.appendingPathComponent(folder.rawValue,isDirectory:true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false; panel.resolvesAliases = false; panel.showsHiddenFiles = true
        panel.directoryURL = target
        panel.prompt = String(localized:"Grant Access")
        panel.message = String(localized:"Grant Agent Dashboard access to this folder. It writes only its own hook entries, backups and records.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL.path == target.path else { return }
        do { try remember(url,as:folder) } catch { return }
        request.folders.removeAll { $0 == folder }
        if request.folders.isEmpty { preview(request.action,agents:request.agents) } else { sheet = .access(request) }
    }

    /// `~/.agent-dashboard` may not exist yet. A save panel can authorize
    /// creating exactly that folder; the App never creates it otherwise.
    func createDashboardFolder() {
        guard let host, case .access(var request)? = sheet else { return }
        let target = host.appendingPathComponent(Folder.dashboard.rawValue,isDirectory:true)
        let panel = NSSavePanel()
        panel.directoryURL = host; panel.nameFieldStringValue = Folder.dashboard.rawValue
        panel.showsHiddenFiles = true; panel.canCreateDirectories = false
        panel.prompt = String(localized:"Create")
        panel.message = String(localized:"Create the folder Agent Dashboard uses for its hook records.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL.path == target.path, mkdir(url.path,0o700) == 0 || errno == EEXIST else {
            createFailed = true; return
        }
        do { try remember(url,as:.dashboard) } catch { createFailed = true; return }
        createFailed = false
        request.folders.removeAll { $0 == .dashboard }
        if request.folders.isEmpty { preview(request.action,agents:request.agents) } else { sheet = .access(request) }
    }

    // MARK: Flow

    /// Install or uninstall after the user reviews a preview.
    func start(_ action: Action, agents: [BridgeAgent]) {
        guard !working, !agents.isEmpty, host != nil else { return }
        guard !Self.transientLocation else { sheet = .outcome(.init(action:action,agents:agents,problem:.moved,partial:false)); return }
        let missing = BridgeInstallRoots.written(by:agents).filter { !hasGrant($0) }
        createFailed = false
        if missing.isEmpty { preview(action,agents:agents) }
        else { sheet = .access(.init(action:action,agents:agents,folders:missing)) }
    }

    private func preview(_ action: Action, agents: [BridgeAgent]) {
        guard let host else { return }
        let grants = savedGrants(for:agents)
        working = true; sheet = nil
        Task {
            let result = await Task.detached(priority:.userInitiated) {
                Self.plans(action,agents:agents,host:host,grants:grants)
            }.value
            working = false
            switch result {
            case let .success((plans,skipped)) where !plans.isEmpty:
                sheet = .preview(.init(action:action,plans:plans,skipped:skipped))
            case .success:
                sheet = .outcome(.init(action:action,agents:agents,problem:.other,partial:false))
            case let .failure(error):
                // A refused grant is useless; ask for it again next time.
                if (error as? BridgeFailure) == .denied { grants.keys.forEach(forget) }
                var problem = Self.problem(error)
                if problem == .changed, action == .install, agents.contains(where:{ rows?[$0]?.state == .error }) {
                    problem = .unfinished
                }
                sheet = .outcome(.init(action:action,agents:agents,problem:problem,partial:false))
            }
        }
    }

    func confirm(_ preview: Preview) {
        guard let host, !working else { return }
        let agents = preview.plans.map(\.agent)
        let grants = savedGrants(for:agents)
        let plans = preview.plans.filter(\.changed)
        working = true; sheet = nil
        Task {
            let error = await Task.detached(priority:.userInitiated) {
                Self.apply(plans,host:host,grants:grants)
            }.value
            working = false
            if let error {
                sheet = .outcome(.init(action:preview.action,agents:agents,problem:Self.problem(error),partial:true))
            } else {
                if preview.action == .uninstall {
                    // Least privilege: drop write access to an agent folder
                    // the App no longer manages.
                    for agent in agents { forget(.init(agent)) }
                } else if integration.state != .connected, let dashboard = bookmark(.dashboard) {
                    integration.connectThroughDashboard(dashboard)
                }
                sheet = .outcome(.init(action:preview.action,agents:agents,problem:nil,partial:false))
            }
            refresh()
        }
    }

    func dismiss() { sheet = nil }

    /// Status rows and which profiles exist. Reads only; never publishes.
    func refresh() {
        // Also retires a read still in flight when this refresh exits early.
        refreshGeneration += 1; let generation = refreshGeneration
        guard let host else { rows = nil; found = []; return }
        found = Set(BridgeAgent.allCases.filter {
            FileManager.default.fileExists(atPath:host.appendingPathComponent(Folder($0).rawValue).path)
        })
        guard let dashboard = bookmark(.dashboard) else { rows = nil; return }
        Task {
            let status = await Task.detached(priority:.utility) { Self.status(host:host,dashboard:dashboard) }.value
            // An older read finishing late must not replace a newer one.
            guard generation == refreshGeneration else { return }
            rows = status.map { Dictionary(uniqueKeysWithValues:$0.agents.map { ($0.agent,$0) }) }
        }
    }

    // MARK: Background work (no main-actor state)

    /// Resolve and start access to each granted folder, exactly at its path.
    private nonisolated static func open(_ grants: [Folder:Data], host: URL) throws -> [URL] {
        var started: [URL] = []
        do {
            for (folder,data) in grants {
                var stale = false
                let url = try URL(resolvingBookmarkData:data,options:[.withSecurityScope,.withoutUI,.withoutMounting],
                                  relativeTo:nil,bookmarkDataIsStale:&stale)
                guard !stale, url.standardizedFileURL.path == host.appendingPathComponent(folder.rawValue).path,
                      url.startAccessingSecurityScopedResource() else { throw BridgeFailure.denied }
                started.append(url)
            }
        } catch { started.forEach { $0.stopAccessingSecurityScopedResource() }; throw error }
        return started
    }

    private nonisolated static func plans(_ action: Action, agents: [BridgeAgent], host: URL,
                                          grants: [Folder:Data]) -> Result<([BridgeInstaller.Plan],[BridgeAgent]),Error> {
        do {
            let started = try open(grants,host:host); defer { started.forEach { $0.stopAccessingSecurityScopedResource() } }
            let installer = BridgeInstaller(roots:.selected(home:host),helpersDirectory:helpers)
            var plans: [BridgeInstaller.Plan] = [], skipped: [BridgeAgent] = [], first: Error?
            for agent in agents {
                // Like `--all`, one unsafe file does not block the others.
                do { plans.append(try installer.plan(action,agent:agent)) }
                catch { if agents.count == 1 { throw error }; skipped.append(agent); first = first ?? error }
            }
            if plans.isEmpty, let first { throw first }
            return .success((plans,skipped))
        } catch { return .failure(error) }
    }

    private nonisolated static func apply(_ plans: [BridgeInstaller.Plan], host: URL, grants: [Folder:Data]) -> Error? {
        do {
            let started = try open(grants,host:host); defer { started.forEach { $0.stopAccessingSecurityScopedResource() } }
            let installer = BridgeInstaller(roots:.selected(home:host),helpersDirectory:helpers)
            for plan in plans { try installer.apply(plan) }
            return nil
        } catch { return error }
    }

    private nonisolated static func status(host: URL, dashboard: Data) -> BridgeInstallStatus? {
        guard let started = try? open([.dashboard:dashboard],host:host) else { return nil }
        defer { started.forEach { $0.stopAccessingSecurityScopedResource() } }
        return BridgeInstaller(roots:.selected(home:host),helpersDirectory:helpers).status()
    }

    nonisolated static func problem(_ error: Error) -> Problem {
        switch error as? BridgeFailure {
        case .denied, .absent: .access
        case .changed: .changed
        case .notBundled: .moved
        case .unsafeFile, .unowned, .invalidPath, .tooLarge, .badConfiguration, .unsupported: .unsafe
        default: .other
        }
    }
}
