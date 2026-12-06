import Darwin
#if !ADBRIDGE_EMBEDDED
import ADBridgeKit
#endif
import Foundation

public struct BridgeInstaller: Sendable {
    public enum Action: String, Sendable { case install, uninstall }
    /// One previewed change. Entries are the exact JSON written or removed;
    /// the user's other configuration content never appears here.
    public enum Change: Sendable, Equatable {
        case link(name: String, repair: Bool)
        case createFile, removeFile
        case callback(event: String, entry: String, adding: Bool)
    }
    public struct Plan: Sendable {
        public let agent: BridgeAgent
        public let action: Action
        public let changed: Bool
        public let changes: [Change]
        /// The original file's backup is gone: only owned entries are removed.
        public let backupMissing: Bool
        public var summary: String {
            var lines = [agent.configPath + " (non-blocking callbacks only)"]
            if backupMissing {
                lines.append("Backup not found: removing only Agent Dashboard entries; other content, including any empty hook lists, stays as it is now.")
            }
            guard changed else { return (lines + ["No change."]).joined(separator:"\n") }
            for change in changes {
                switch change {
                case let .link(name,repair): lines.append(repair ? "~ back up and repair stable link: " + name : "+ stable helper link: " + name)
                case .createFile: lines.append("+ personal hook file")
                case .removeFile: lines.append("- personal hook file (originally absent)")
                case let .callback(event,entry,adding): lines.append((adding ? "+ " : "- ") + event + ": " + entry)
                }
            }
            return lines.joined(separator:"\n")
        }
        fileprivate let before, after: Data?
        fileprivate let owner: UUID?
        fileprivate let installation: UUID?
        fileprivate let mode: mode_t?
        fileprivate let inode: ino_t?
        fileprivate let linkTargets: [String:String]
    }
    fileprivate struct Receipt: Codable {
        var id: UUID
        var originallyPresent: Bool
        var backup: String?
        var createdHooksDirectory: Bool?
        var revoked: Bool? = nil
    }

    let home: URL
    let helpersDirectory: URL
    private let roots: BridgeInstallRoots
    /// The user-run installer.
    public init(home: URL, helpersDirectory: URL) { self.init(roots:.walking(home:home),helpersDirectory:helpersDirectory) }
    public init(roots: BridgeInstallRoots, helpersDirectory: URL) {
        self.roots = roots; home = roots.home; self.helpersDirectory = helpersDirectory
    }
    /// Stable links must name a copy that stays where it is (DEV-164): not a
    /// translocated copy macOS removes later, and not one on a read-only volume
    /// such as a mounted disk image, which goes away when it is ejected.
    public static func isTransientLocation(_ app: URL, volumeIsReadOnly: (URL) -> Bool = {
        (try? $0.resourceValues(forKeys:[.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
    }) -> Bool {
        app.path.contains("/AppTranslocation/") || volumeIsReadOnly(app)
    }
    public func profileExists(_ agent: BridgeAgent) throws -> Bool {
        do { _ = try roots.open(.init(agent),false); return true }
        catch BridgeFailure.absent { return false }
    }
    private func meta(create: Bool = false) throws -> BridgeDirectory { try roots.open(.dashboard,create) }
    private func receipts(create: Bool = false) throws -> BridgeDirectory {
        try meta(create:create).child("installer",create:create,privateMode:true)
    }
    private func config(_ agent: BridgeAgent, createHooks: Bool = false) throws -> (BridgeDirectory,String) {
        switch agent {
        case .claude: return (try roots.open(.claude,false),"settings.json")
        case .codex: return (try roots.open(.codex,false),"hooks.json")
        case .copilot: return (try roots.open(.copilot,false).child("hooks",create:createHooks),"agent-dashboard.json")
        }
    }
    private func readConfig(_ agent: BridgeAgent) throws -> BridgeDirectory.File? {
        do { let (dir,n) = try config(agent); return try dir.read(n,limit:HookConfig.limit,privateMode:false) }
        catch BridgeFailure.absent { return nil }
    }
    private func receipt(_ agent: BridgeAgent) throws -> Receipt? {
        do {
            guard let f = try receipts().read(agent.rawValue + ".json") else { return nil }
            let record = try JSONDecoder().decode(Receipt.self,from:f.data)
            let base = switch agent { case .claude: "settings.json"; case .copilot: "agent-dashboard.json"; case .codex: "hooks.json" }
            guard record.backup == (record.originallyPresent ? base+".adb-backup-"+record.id.uuidString : nil) else { throw BridgeFailure.badConfiguration }
            return record
        } catch BridgeFailure.absent { return nil }
    }
    public func status() -> BridgeInstallStatus { status(revoking: nil) }

    private func status(revoking: BridgeAgent?) -> BridgeInstallStatus {
        // App copies and helpers from before Codex support reject a status
        // that lists Codex. List Codex only while this installer has a Codex
        // receipt, so an unrelated or unreadable ~/.codex/hooks.json (for
        // example a dotfile-manager symlink) cannot stop their event capture.
        let listsCodex = (try? receipts().read(BridgeAgent.codex.rawValue + ".json")) != nil
        return .init(v:1,updatedAt:.now,agents:BridgeAgent.allCases.map { agent in
            if revoking == agent { return BridgeInstallRow(agent:agent,state:.notInstalled,configPath:agent.configPath) }
            let state: BridgeInstallState
            var installation: UUID?, update: Bool?
            do {
                let record = try receipt(agent)
                let cfg = try HookConfig(agent:agent,existing:readConfig(agent)?.data,installation:record?.id)
                if record?.revoked != true, record != nil, (try? cfg.namesInstalled()) == true {
                    try validateHelpers()
                    // Compare with the links the last confirmed install published,
                    // so `status` from another copy of the App cannot report a
                    // working registration as broken (and stop event capture).
                    let links = try existingLinks()
                    state = links == (try publishedLinks() ?? wantedLinks) && Self.usable(links) ? .installed : .error
                    if state == .installed { installation = record?.id; update = (try? cfg.missingCallbacks())?.isEmpty == false }
                }
                else if record != nil || (try? cfg.managedCount()) != 0 { state = .error }
                else { state = .notInstalled }
            } catch { state = .error }
            return BridgeInstallRow(agent:agent,state:state,configPath:agent.configPath,installationID:installation,
                                    updateAvailable:update)
        }.filter { $0.agent != .codex || (listsCodex && $0.state != .notInstalled) })
    }
    private func publish(_ state: BridgeInstallStatus) throws {
        do {
            let dir = try meta().child("island",privateMode:true)
            try dir.put(BridgeJSON.encode(state),name:"installer-status.json",existing:dir.read("installer-status.json"))
        } catch BridgeFailure.absent { return }
    }
    @discardableResult public func refreshStatus() throws -> BridgeInstallStatus {
        do {
            let lock = try meta().lock("installer-lock")
            defer { withExtendedLifetime(lock) {} }
            try lock.check(in:meta())
            let state = status()
            try publish(state)
            return state
        } catch BridgeFailure.absent { return status() }
    }
    public func plan(_ action: Action, agent: BridgeAgent) throws -> Plan {
        if action == .install, try !profileExists(agent) { throw BridgeFailure.absent }
        let file = try readConfig(agent)
        let record = try receipt(agent)
        let installation = record?.id ?? (action == .install ? UUID() : nil)
        var cfg = try HookConfig(agent:agent,existing:file?.data,installation:installation)
        let beforeConfig = cfg
        var after = file?.data, backupMissing = false
        switch action {
        case .install:
            // Finish a failed uninstall before creating a new registration.
            if record?.revoked == true { throw BridgeFailure.changed }
            // An untracked look-alike registration might belong to the user.
            if record == nil, try cfg.managedCount() > 0 { throw BridgeFailure.unowned }
            try cfg.add(); after = cfg.data
        case .uninstall:
            if let record {
                let (dir,_) = try config(agent)
                var original: Data?, restorable = true
                if let backup = record.backup {
                    // A deleted backup only rules out the byte-for-byte restore;
                    // removing the owned entries is still possible and safe.
                    if let saved = try dir.read(backup,limit:HookConfig.limit) { original = saved.data }
                    else { restorable = false; backupMissing = true }
                }
                // An earlier installer registered fewer callbacks; rebuild
                // the registration that is actually present.
                let missing = Set(try cfg.missingCallbacks())
                var installed = try HookConfig(agent:agent,existing:original,installation:installation)
                try installed.add(only:agent.callbacks.filter { !missing.contains($0) })
                if restorable && installed.data == file?.data { after = original } // restore original formatting (or absence)
                else if file != nil { try cfg.remove(); after = cfg.data }
            }
        }
        let links = action == .install ? try existingLinks() : [:]
        if action == .install {
            try validateHelpers()
            if record == nil, links.contains(where: { wantedLinks[$0.key] != $0.value }) {throw BridgeFailure.unowned}
        }
        let repair = action == .install && links != wantedLinks
        let changed = after != file?.data || (action == .uninstall && record != nil) || repair
        var changes: [Change] = []
        if changed {
            if repair { for key in wantedLinks.keys.sorted() where wantedLinks[key] != links[key] {
                changes.append(.link(name:key,repair:links[key] != nil))
            } }
            if file == nil && after != nil { changes.append(.createFile) }
            if file != nil && after == nil { changes.append(.removeFile) }
            let afterConfig = try HookConfig(agent:agent,existing:after,installation:installation)
            for event in agent.callbacks {
                guard try beforeConfig.has(event) != afterConfig.has(event) else { continue }
                guard let installation else { throw BridgeFailure.unowned }
                let entry = try JSONSerialization.data(withJSONObject: HookConfig.entry(agent,event,installation:installation),
                                                       options:[.sortedKeys,.withoutEscapingSlashes])
                changes.append(.callback(event:event,entry:String(decoding:entry,as:UTF8.self),adding:action == .install))
            }
        }
        return Plan(agent:agent,action:action,changed:changed,changes:changes,backupMissing:backupMissing,
                    before:file?.data,after:after,owner:record?.id,installation:installation,
                    mode:file?.mode,inode:file?.inode,linkTargets:links)
    }
    private func publishedLinks() throws -> [String:String]? {
        do {
            guard let file = try receipts().read("helper-links.json") else { return nil }
            return try BridgeJSON.decode([String:String].self,file.data)
        } catch BridgeFailure.absent { return nil }
    }
    /// Both stable links name executable regular files directly, as
    /// `validateHelpers` requires of the running copy (no further symlink).
    private static func usable(_ links: [String:String]) -> Bool {
        links.count == 2 && links.values.allSatisfy { target in
            var st = stat()
            return lstat(target,&st) == 0 && st.st_mode & S_IFMT == S_IFREG && st.st_mode & 0o111 != 0
        }
    }
    private var wantedLinks: [String:String] {
        Dictionary(uniqueKeysWithValues:["adb-hook","adb-hooks"].map { ($0,helpersDirectory.appendingPathComponent($0).path) })
    }
    private func existingLinks() throws -> [String:String] {
        do {
            let bin = try meta().child("bin",privateMode:true); var result:[String:String]=[:]
            for name in wantedLinks.keys { result[name] = try bin.linkTarget(name) }
            return result
        } catch BridgeFailure.absent {return [:]}
    }
    private func validateHelpers() throws {
        // Resolve the location from the running installer, never from hook input.
        guard helpersDirectory.lastPathComponent == "Helpers",
              helpersDirectory.deletingLastPathComponent().lastPathComponent == "Contents",
              helpersDirectory.deletingLastPathComponent().deletingLastPathComponent().pathExtension == "app" else { throw BridgeFailure.notBundled }
        for name in ["adb-hook","adb-hooks"] {
            let p = helpersDirectory.appendingPathComponent(name).path
            var st = stat(); guard lstat(p,&st)==0, st.st_mode & S_IFMT == S_IFREG,
                                   st.st_mode & 0o111 != 0 else { throw BridgeFailure.notBundled }
        }
    }
    package func prepareRespond(spool: URL, executable: URL, session: UUID, tool: RespondTool,
                        reviewTimeout: RespondReviewTimeout?) throws {
        try validateHelpers()
        guard RespondWriteLaunch.validSpool(spool) else { throw BridgeFailure.invalidPath }
        let mailbox = try IslandPermissionMailbox(directory:spool,lane:.respond)
        guard let owner = try mailbox.currentRespondOwner() else { throw BridgeFailure.unowned }
        let store = try RespondInvocationStore(root:spool,preparing:true)
        let directory = tool == .plan
            ? try RespondPlanDirectory.captureConfiguredProfile(home:home,environment:ProcessInfo.processInfo.environment)
            : nil
        _ = try store.prepare(executable:executable,session:session,lifetimeSeconds:600,readerOwner:owner,
                              tool:tool,planDirectory:directory,
                              hook:helpersDirectory.appendingPathComponent("adb-hook"),reviewTimeout:reviewTimeout)
        guard try mailbox.currentRespondOwner() == owner else { throw BridgeFailure.changed }
    }

    package func prepareCodexNotice(spool: URL, executable: URL, permit: UUID) throws {
        try validateHelpers()
        guard RespondWriteLaunch.validSpool(spool) else { throw BridgeFailure.invalidPath }
        let mailbox = try IslandPermissionMailbox(directory:spool,lane:.codexShell)
        guard try mailbox.currentRespondOwner() != nil else { throw BridgeFailure.unowned }
        let store = try CodexShellInvocationStore(root:spool,preparing:true)
        try store.prepare(id:permit,executable:executable,hook:helpersDirectory.appendingPathComponent("adb-hook"),
                          workspace:FileManager.default.currentDirectoryPath)
    }

    private func prepare(_ planned: [String:String]) throws -> (BridgeDirectory,BridgeDirectory) {
        try validateHelpers()
        let base = try meta(create:true), bin = try base.child("bin",create:true,privateMode:true)
        for name in ["adb-hook","adb-hooks"] {
            let target=helpersDirectory.appendingPathComponent(name).path
            // Earlier agents in the same confirmed --all operation can already
            // have created the exact expected links.
            if try bin.linkTarget(name) != target {
                try bin.repairStableLink(name:name,target:target,previous:planned[name])
            }
        }
        let spool = try base.child("island",create:true,privateMode:true)
        for name in ["events","sessions"] { _ = try spool.child(name,create:true,privateMode:true) }
        let store = try receipts(create:true)
        let key = "helper-links.json"
        let previous = try store.read(key)
        if try previous.map({ try BridgeJSON.decode([String:String].self,$0.data) }) != wantedLinks {
            try store.put(BridgeJSON.encode(wantedLinks),name:key,existing:previous)
        }
        return (store, spool)
    }
    public func apply(_ p: Plan) throws {
        guard p.changed else { return }
        let lock = try meta(create:p.action == .install).lock("installer-lock")
        defer { withExtendedLifetime(lock) {} }
        try lock.check(in:meta())
        let currentReceipt = try receipt(p.agent)
        guard currentReceipt?.id == p.owner else { throw BridgeFailure.changed }
        if p.action == .install, currentReceipt?.revoked == true { throw BridgeFailure.changed }
        // Never invent an agent installation; only a verified personal hook
        // subdirectory (Copilot) may need creating inside an existing profile.
        let profile = try roots.open(.init(p.agent),false)
        var createdHooksDirectory = false
        if p.agent == .copilot && p.action == .install {
            do { _ = try profile.child("hooks") } catch BridgeFailure.absent { createdHooksDirectory = true }
        }
        let (dir,name) = try config(p.agent,createHooks:p.action == .install)
        let previous = try dir.read(name,limit:HookConfig.limit,privateMode:false)
        guard previous?.data == p.before, previous?.mode == p.mode, previous?.inode == p.inode else { throw BridgeFailure.changed }
        let store: BridgeDirectory
        switch p.action {
        case .install: (store,_) = try prepare(p.linkTargets)
        case .uninstall:
            store = try receipts()
            let key = p.agent.rawValue + ".json"
            guard var withdrawn = currentReceipt, let prior = try store.read(key) else { throw BridgeFailure.changed }
            if withdrawn.revoked != true {
                // Persist before touching the hook file. Status refresh is
                // not an implicit rollback of an unsuccessful uninstall.
                withdrawn.revoked = true
                try store.put(BridgeJSON.encode(withdrawn),name:key,existing:prior)
            }
            try publish(status(revoking:p.agent))
        }
        let key = p.agent.rawValue + ".json", priorRecord = try store.read(key)
        if p.before != p.after {
            let backupID: UUID
            if p.action == .install && priorRecord == nil {
                guard let installation = p.installation else { throw BridgeFailure.unowned }
                backupID = installation
            } else { backupID = UUID() }
            let backup = previous.map { _ in name+".adb-backup-"+backupID.uuidString }
            if let backup, let previous { try dir.put(previous.data,name:backup) }
            if p.action == .install && priorRecord == nil {
                let new = Receipt(id:backupID,originallyPresent:previous != nil,backup:backup,createdHooksDirectory:createdHooksDirectory)
                try store.put(BridgeJSON.encode(new),name:key)
            }
            if let bytes = p.after { try dir.put(bytes,name:name,existing:previous,mode:previous?.mode ?? 0o600) }
            else if let previous { try dir.remove(name,previous:previous) }
        }
        if p.action == .uninstall, let priorRecord { try store.remove(key,previous:priorRecord) }
        if p.action == .uninstall && p.agent == .copilot && currentReceipt?.createdHooksDirectory == true {
            // Backups and any user's files keep a directory nonempty. Never
            // remove them in order to clean up a directory.
            _ = unlinkat(profile.fd, "hooks", AT_REMOVEDIR)
        }
        try publish(status())
        if p.action == .uninstall, try BridgeAgent.allCases.allSatisfy({ try receipt($0) == nil }) {
            let bin = try meta().child("bin",privateMode:true)
            // An .app can move after installation. Compare to the last
            // exact targets we published, not the current installer's path.
            if let file = try store.read("helper-links.json") {
                let managed = try BridgeJSON.decode([String:String].self,file.data)
                guard Set(managed.keys) == Set(wantedLinks.keys) else { throw BridgeFailure.changed }
                for (name,target) in managed { try bin.removeStableLink(name:name,target:target) }
                try store.remove("helper-links.json",previous:file)
            }
        }
    }
}
