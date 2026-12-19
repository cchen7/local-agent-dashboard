import Darwin
import Foundation
import Synchronization
@preconcurrency import Dispatch

public struct BridgeSpoolIdentity: Codable, Equatable, Sendable {
    public let device: Int64, inode: UInt64, born: Int64, nanos: Int64
}

public struct IslandSpool: Sendable {
    private static let journalCleanupBatch = 16
    private final class Unconsumable: Sendable {
        let items = Mutex<[String:String]>([:])
    }
    private let unconsumable = Unconsumable()
    public let directory: URL
    private let selected: BridgeDirectory?, paths: [String: BridgeDirectory]
    private let physicalPath: String?
    public init(directory: URL) { self.directory = directory; selected = nil; paths = [:]; physicalPath = nil }
    /// App-only entry: accept only the installer's private spool at the exact
    /// host-home path, with a valid installer status and pinned child directories.
    public init(selectedDirectory url: URL, hostHome: URL, identity: BridgeSpoolIdentity? = nil) throws {
        guard hostHome.isFileURL, hostHome.path != "/" else { throw BridgeFailure.invalidPath }
        let expected = hostHome.appendingPathComponent(".agent-dashboard/island").path
        let root = try BridgeDirectory.selected(url, expectedPath:expected)
        if let identity, try root.identity() != identity { throw BridgeFailure.changed }
        self.directory = url; selected = root; physicalPath = expected
        paths = ["events":try root.child("events",privateMode:true), "sessions":try root.child("sessions",privateMode:true)]
        guard try installerStatus() != nil else { throw BridgeFailure.unowned }
    }
    public func selectedIdentity() throws -> BridgeSpoolIdentity { try root().identity() }
    private func root() throws -> BridgeDirectory {
        if let selected, let physicalPath { try selected.checkPath(physicalPath); return selected }
        return try .anchor(directory, privateMode:true)
    }
    private func area(_ name: String, under base: BridgeDirectory? = nil) throws -> BridgeDirectory {
        let current = try (base ?? root()).child(name, privateMode:true)
        guard let pinned = paths[name] else { return current }
        guard try pinned.identity() == current.identity() else { throw BridgeFailure.changed }
        return pinned
    }
    /// An expired heartbeat signals unavailability, not transfer of the
    /// right to drain the queue. A paused process still holds this inode lock.
    public final class Reader: Sendable {
        private let spool: IslandSpool
        fileprivate let lease: BridgeDirectory.Lock
        private let owner: UUID
        private let permissionLease: BridgeDirectory.Lock?
        private let mailbox: IslandPermissionMailbox?
        private let retention = RespondRetention()

        fileprivate init(spool: IslandSpool, lease: BridgeDirectory.Lock, owner: UUID,
                         permissionLease: BridgeDirectory.Lock?, mailbox: IslandPermissionMailbox?) {
            self.spool = spool; self.lease = lease; self.owner = owner; self.permissionLease = permissionLease
            self.mailbox = mailbox
        }
        deinit { spool.releaseHeartbeat(owner:owner,lease:lease) }
        public func pulse() throws { try spool.pulse(owner:owner,lease:lease) }
        public func consumeEvents(now: Date = .now) throws -> BridgeBatch {
            try spool.consumeEvents(now:now,lease:lease)
        }
        public func snapshot(for installations: [BridgeAgent:UUID], now: Date = .now) throws -> [BridgeEvent] {
            try spool.sessionSnapshot(now:now,installations:installations,lease:lease)
        }
        public func prune() throws {
            let root = try spool.checkReader(lease)
            let now = Date.now
            _ = try spool.prune(now:now,lease:lease)
            _ = retention.prune(in:root,now:now) { _ = try self.spool.checkReader(self.lease) }
        }
        package func pendingPermissions() throws -> [BridgePermissionRequest] {
            try permissionMailbox().list(owner:owner,lease:lease)
        }
        package func permissionInventory(now: Date = .now) throws -> IslandPermissionMailbox.Inventory {
            try permissionMailbox().inventory(owner:owner,lease:lease,now:now)
        }
        /// Changes to this lane's request folder; see `IslandPermissionMailbox.changes()`.
        package func permissionChanges() throws -> AsyncStream<Void> {
            try permissionMailbox().changes()
        }
        package func answerPermission(_ request: BridgePermissionRequest, decision: BridgePermissionDecision) throws {
            try permissionMailbox().answer(request,decision:decision,owner:owner,lease:lease)
        }
        package func answerOldestPermission(_ request: BridgePermissionRequest, decision: BridgePermissionDecision) throws {
            try permissionMailbox().answer(request,decision:decision,owner:owner,lease:lease,oldestOnly:true)
        }
        private func permissionMailbox() throws -> IslandPermissionMailbox {
            guard let permissionLease, let mailbox else { throw BridgeFailure.unowned }
            let dir = try spool.checkReader(lease)
            try permissionLease.check(in:dir)
            return mailbox
        }
    }

    public func acquireReader() throws -> Reader {
        try acquireReader(lane:nil)
    }

    package func acquirePermissionReader() throws -> Reader {
        try acquireReader(lane:.fixture)
    }

    package func acquireRespondReader() throws -> Reader {
        try acquireReader(lane:.respond)
    }

    package func acquireCodexShellReader() throws -> Reader {
        try acquireReader(lane:.codexShell)
    }

    private func acquireReader(lane: BridgePermissionLane?) throws -> Reader {
        guard selected != nil else { throw BridgeFailure.unowned }
        let dir = try root()
        let lease = try dir.lock("reader-lock")
        let owner = UUID()
        if lane == .respond {
            // Created only after explicit App opt-in in the selected private
            // spool. The app produces no requests and touches no agent config.
            for name in ["requests","responses"] { _ = try dir.child(name,create:true,privateMode:true) }
        } else if lane == .codexShell {
            _ = try dir.child(IslandPermissionMailbox.codexInboxName,create:true,privateMode:true)
        }
        let permissionLease = try lane.map { try dir.lock(IslandPermissionMailbox.leaseName(owner,lane:$0)) }
        let mailbox = try lane.map { try IslandPermissionMailbox(directory:directory,root:dir,scoped:true,lane:$0) }
        let reader = Reader(spool:self,lease:lease,owner:owner,permissionLease:permissionLease,mailbox:mailbox)
        try reader.pulse()
        return reader
    }

    @discardableResult private func checkReader(_ lease: BridgeDirectory.Lock?) throws -> BridgeDirectory {
        let root = try root()
        if selected != nil {
            guard let lease else { throw BridgeFailure.unowned }
            try lease.check(in:root)
        }
        return root
    }

    private func pulse(owner: UUID, lease: BridgeDirectory.Lock) throws {
        let dir = try checkReader(lease), token = Data(owner.uuidString.utf8)
        let old = try dir.read("heartbeat",limit:128)
        if let old, old.data == token { try dir.touchHeartbeat("heartbeat",expected:old); return }
        try dir.put(token,name:"heartbeat",existing:old)
    }
    private func releaseHeartbeat(owner: UUID, lease: BridgeDirectory.Lock) {
        guard let dir = try? checkReader(lease), let file = try? dir.read("heartbeat",limit:128),
              file.data == Data(owner.uuidString.utf8) else { return }
        try? dir.remove("heartbeat",previous:file)
    }
    static func sessionName(_ e: BridgeEvent) -> String {
        // Case-distinct native IDs stay separate on a case-insensitive disk.
        // A 128-byte ID fits in one component using a single-case alphabet.
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)
        var output = Array(sessionPrefix(e.agent,e.installationID).utf8), bits = 0, pending: UInt16 = 0
        for byte in e.sessionID.utf8 {
            pending = (pending << 8) | UInt16(byte); bits += 8
            while bits >= 5 { bits -= 5; output.append(alphabet[Int((pending >> bits) & 31)]) }
        }
        if bits > 0 { output.append(alphabet[Int((pending << (5-bits)) & 31)]) }
        return String(decoding:output,as:UTF8.self)
    }
    private static func sessionPrefix(_ agent: BridgeAgent, _ installation: UUID) -> String {
        agent.rawValue + "-" + installation.uuidString + "-"
    }
    private static func sessionFolder(_ name: String) -> Bool {
        BridgeAgent.allCases.contains { agent in
            let prefix = agent.rawValue + "-"
            guard name.hasPrefix(prefix) else { return false }
            let suffix = name.dropFirst(prefix.count)
            let id = suffix.dropFirst(36).first == "-" && UUID(uuidString:String(suffix.prefix(36))) != nil
                ? suffix.dropFirst(37) : suffix // include old journals in pruning, never in replay
            return (1...205).contains(id.utf8.count)
                && id.utf8.allSatisfy { (97...122).contains($0) || (50...55).contains($0) }
        }
    }
    static func eventName(_ e: BridgeEvent) -> String {
        String(format: "%016lld", Int64(e.timestamp.timeIntervalSince1970 * 1000) * 10 + Int64(order(e))) + "-" + e.id.uuidString + ".json"
    }
    static func eventFilename(_ name: String) -> Bool {
        name.utf8.count == 58 && name.hasSuffix(".json") && name.dropFirst(16).first == "-" &&
        name.prefix(16).utf8.allSatisfy { (48...57).contains($0) } &&
        UUID(uuidString: String(name.dropFirst(17).dropLast(5))) != nil
    }

    /// The callback's registration, queue and recovery copy share one root.
    /// A concurrent rename can invalidate publication, but cannot redirect
    /// a held descriptor into a newly installed spool or child directory.
    package struct RegisteredWriter: Sendable {
        fileprivate let path: URL
        fileprivate let root, sessions, events: BridgeDirectory

        package func record(_ input: BridgeEvent) throws {
            guard input.valid else { throw BridgeFailure.badConfiguration }
            // Repeat the no-link walk for identity only. All I/O below
            // still uses the original descriptors, not the re-opened names.
            guard try BridgeDirectory.anchor(path,privateMode:true).identity() == root.identity()
            else { throw BridgeFailure.changed }
            try root.checkPrivateChild("sessions",held:sessions)
            try root.checkPrivateChild("events",held:events)
            guard try IslandSpool.readInstallerStatus(in:root)?.installations[input.agent] == input.installationID else { return }
            try IslandSpool.publish(input,sessions:sessions,events:events)
        }
    }

    package func registeredWriter() throws -> RegisteredWriter {
        guard selected == nil else { throw BridgeFailure.unowned }
        let dir = try root()
        return .init(path:directory,root:dir,sessions:try area("sessions",under:dir),events:try area("events",under:dir))
    }

    /// The installer alone creates the directory structure. A missing spool
    /// never makes the agent wait and the event bridge never recreates it.
    public func record(_ input: BridgeEvent) throws {
        guard input.valid else { throw BridgeFailure.badConfiguration }
        let dir = try root()
        try Self.publish(input,sessions:try area("sessions",under:dir),events:try area("events",under:dir))
    }

    private static func publish(_ input: BridgeEvent, sessions: BridgeDirectory, events: BridgeDirectory) throws {
        let name = Self.sessionName(input)
        let journal = try sessions.child(name,create:true,privateMode:true)
        // Distinct atomic publications cannot overwrite one another. Write
        // the recovery copy first, but never make publication wait for cleanup.
        let filename = Self.eventName(input), data = try BridgeJSON.encode(input)
        try journal.put(data,name:filename)
        try events.put(data,name:filename)
        // A record excluded by retention in this batch cannot be retained
        // in the full journal: enough newer statuses, boundaries or tied
        // starts were already seen. Recovery still scans the full journal.
        guard let history = try? checkpoints(journal, session:name, upTo:Self.journalCleanupBatch) else { return }
        let retained = Set(Self.retained(history).map(\.name))
        for r in history where !retained.contains(r.name) {
            try? journal.remove(r.name,previous:r.file)
        }
    }
    private struct Checkpoint {
        let name: String, file: BridgeDirectory.File, event: BridgeEvent
    }
    private static func retained(_ history: [Checkpoint]) -> [Checkpoint] {
        guard let latest = history.last else { return [] }
        guard let boundary = history.last(where: { $0.event.event.isBoundary }) else { return [latest] }
        var result = [boundary]
        if boundary.event.event == .sessionStart,
           let tied = history.last(where: {
               $0.event.event == .sessionStart && $0.event.timestamp == boundary.event.timestamp && $0.name != boundary.name
           }) {
            result.insert(tied,at:0)
        }
        // A lazy Copilot start follows the prompt it answers (EXP-I1). Recovery
        // must replay that prompt too, unless an end separates them.
        if boundary.event.agent == .copilot, boundary.event.event == .sessionStart, latest.name == boundary.name,
           let index = history.lastIndex(where: { !$0.event.event.isBoundary }),
           !history[index...].contains(where: { $0.event.event == .sessionEnd }) {
            result.insert(history[index],at:0)
        }
        if latest.name != boundary.name { result.append(latest) }
        return result
    }
    private static func order(_ e: BridgeEvent) -> Int {
        switch e.event {
        case .sessionStart: 0; case .promptSubmit: 1; case .permissionNotice: 2
        case .turnStop: 3; case .turnFail: 4; case .sessionEnd: 5
        }
    }
    private static func older(_ l: BridgeEvent, _ r: BridgeEvent) -> Bool {
        if l.timestamp != r.timestamp { return l.timestamp < r.timestamp }
        if order(l) != order(r) { return order(l) < order(r) }
        return l.id.uuidString < r.id.uuidString
    }
    private static func checkpoints(_ dir: BridgeDirectory, session: String, upTo limit: Int = .max) throws -> [Checkpoint] {
        try dir.names(upTo:limit).filter(Self.eventFilename).compactMap { name in
            guard let f = try? dir.read(name), let e = try? BridgeJSON.decode(BridgeEvent.self,f.data),
                  e.valid, Self.sessionName(e) == session, e.id.uuidString == name.dropFirst(17).dropLast(5) else { return nil }
            return Checkpoint(name:name,file:f,event:e)
        }.sorted { Self.older($0.event,$1.event) }
    }
    private func fingerprint(_ dir: BridgeDirectory, _ name: String) -> String? {
        var st=stat()
        guard fstatat(dir.fd,name,&st,AT_SYMLINK_NOFOLLOW)==0 else {return nil}
        return "\(st.st_dev):\(st.st_ino):\(st.st_mode):\(st.st_size):\(st.st_ctimespec.tv_sec):\(st.st_ctimespec.tv_nsec)"
    }
    package func consumeEvents(limit: Int = 256, now: Date = .now, lease: BridgeDirectory.Lock? = nil) throws -> BridgeBatch {
        try checkReader(lease)
        let dir = try area("events")
        let names = try dir.names().filter(Self.eventFilename).sorted(), present = Set(names)
        let ignored = unconsumable.items.withLock { items in
            items = items.filter { present.contains($0.key) }
            return items
        }
        let eligible = names.filter { name in
            guard let mark=ignored[name] else { return true }
            return fingerprint(dir,name) != mark
        }
        let slice = eligible.prefix(max(1, min(512, limit)))
        var events: [BridgeEvent] = [], rejected = 0, unknown = 0
        for name in slice {
            if let lease, let selected { try lease.check(in:selected) }
            do {
                guard let file = try dir.read(name) else { continue }
                let decoded = try? BridgeJSON.decode(BridgeEvent.self, file.data)
                if let e = decoded, e.valid, e.id.uuidString == name.dropFirst(17).dropLast(5),
                   now.timeIntervalSince(e.timestamp) <= 86400, e.timestamp.timeIntervalSince(now) <= 5 {
                    try dir.remove(name, previous: file); events.append(e)
                } else {
                    try dir.remove(name, previous: file)
                    let version = (try? JSONSerialization.jsonObject(with: file.data) as? [String:Any])?["v"] as? Int
                    if let version, version != 1 { unknown += 1 } else { rejected += 1 }
                }
            } catch {
                rejected += 1
                // A directory, immutable entry or ACL can make unlink fail. Do
                // not include the same unchanged object in the next batch.
                if unlinkat(dir.fd,name,0) != 0, let mark = fingerprint(dir,name) {
                    unconsumable.items.withLock { $0[name] = mark }
                }
            }
        }
        return .init(events: events, rejected: rejected, unknownVersion: unknown, hasMore: eligible.count > slice.count)
    }
    package func sessionSnapshot(now: Date = .now, installations: [BridgeAgent:UUID]? = nil,
                                 lease: BridgeDirectory.Lock? = nil) throws -> [BridgeEvent] {
        try checkReader(lease)
        let dir = try area("sessions")
        let prefixes = installations.map { $0.map { agent,id in Self.sessionPrefix(agent,id) } }
        return try dir.names().filter(Self.sessionFolder).sorted().flatMap { name -> [BridgeEvent] in
            if let prefixes, !prefixes.contains(where: { name.hasPrefix($0) }) { return [] }
            guard let journal = try? dir.child(name,privateMode:true) else { return [] }
            let history = try Self.checkpoints(journal,session:name).filter {
                now.timeIntervalSince($0.event.timestamp) <= 86_400 && $0.event.timestamp.timeIntervalSince(now) <= 5
            }
            // Preserve a boundary's original timestamp, even when the most
            // recent activity is a prompt. Never turn a copied hint into proof.
            return Self.retained(history).map(\.event)
        }
    }
    /// Run on launch and hourly. Only entries in this schema's own namespaces
    /// are eligible; never descend into, or follow, an unexpected object.
    @discardableResult package func prune(now: Date = .now, lease: BridgeDirectory.Lock? = nil) throws -> Int {
        try checkReader(lease)
        var removed = 0
        func removeExpired(_ dir: BridgeDirectory, events: Bool = true) throws {
            for name in try dir.names() {
                let ownTemp = name.hasPrefix(".adb-") && name.hasSuffix(".tmp") &&
                    UUID(uuidString: String(name.dropFirst(5).dropLast(4))) != nil
                guard ownTemp || (events && Self.eventFilename(name)) else { continue }
                var info = stat()
                guard fstatat(dir.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_uid == getuid(),
                      info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
                      now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) > 86_400 else { continue }
                if unlinkat(dir.fd, name, 0) == 0 { removed += 1 }
            }
        }
        try removeExpired(area("events"))
        let sessions = try area("sessions")
        for name in try sessions.names().filter(Self.sessionFolder) {
            guard let dir = try? sessions.child(name,privateMode:true) else { continue }
            var info=stat()
            let stale=fstat(dir.fd,&info)==0 && now.timeIntervalSince1970-Double(info.st_mtimespec.tv_sec)>86400
            try removeExpired(dir)
            if stale { _ = unlinkat(sessions.fd,name,AT_REMOVEDIR) }
        }
        // A writer killed before its rename also leaves a temporary file in a
        // permission folder. Respond's own publications age out through
        // RespondRetention; here only the temporary files go. Like that
        // retention, this cleanup never disconnects the reader.
        let base = try root()
        for area in RespondRetention.Area.allCases {
            guard let dir = try? base.child(area.rawValue,privateMode:true) else { continue }
            try? removeExpired(dir,events:false)
        }
        return removed
    }
    public func installerStatus() throws -> BridgeInstallStatus? {
        try Self.readInstallerStatus(in:root())
    }

    private static func readInstallerStatus(in directory: BridgeDirectory) throws -> BridgeInstallStatus? {
        // An atomic replacement can unlink the old inode between openat
        // and fstat. Retry that read without relaxing link or mode checks.
        let file: BridgeDirectory.File?
        do { file = try directory.read("installer-status.json") }
        catch BridgeFailure.unsafeFile { file = try directory.read("installer-status.json") }
        guard let f = file else { return nil }
        let status = try BridgeJSON.decode(BridgeInstallStatus.self, f.data)
        // An installer from before Codex support lists only Claude Code and
        // Copilot CLI; an agent it does not list is not installed.
        guard status.v == 1, Set(status.agents.map(\.agent)).count == status.agents.count,
              Set(status.agents.map(\.agent)).isSuperset(of:[.claude,.copilot]),
              status.agents.allSatisfy({
                  $0.configPath == $0.agent.configPath && ($0.state == .installed) == ($0.installationID != nil)
              }) else { throw BridgeFailure.badConfiguration }
        return status
    }
    /// Initial yield after both descriptors are open. Finish on invalidation;
    /// caller rebinds the selected spool rather than watching a replaced inode.
    public func changes() throws -> AsyncStream<Void> {
        let root = try root(), events = try area("events"), sessions = try area("sessions")
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let queue = DispatchQueue(label: "AgentDashboard.island.spool")
            let watches = [root, events, sessions].map { directory in
                let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: directory.fd,
                    eventMask: [.write,.delete,.rename,.revoke], queue: queue)
                source.setEventHandler {
                    let invalid: DispatchSource.FileSystemEvent = [.delete,.rename,.revoke]
                    if source.data.intersection(invalid).isEmpty { continuation.yield(()) }
                    else { continuation.finish() }
                }
                source.setCancelHandler { _ = directory.fd }
                source.resume()
                return source
            }
            continuation.onTermination = { _ in for source in watches { source.cancel() } }
            continuation.yield(())
        }
    }
}
