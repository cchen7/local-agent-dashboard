import CryptoKit
import Darwin
import Foundation
import Synchronization

/// Only Respond's own atomic publications carry this mark. It binds the
/// original bytes and file identity to one name in one private directory.
final class RespondRetention: Sendable {
    enum Area: String, CaseIterable, Sendable {
        case requests, responses, invocations = "respond-invocations"
        case codexNotices = "codex-notices"

        func ownsName(_ name: String) -> Bool {
            if self == .codexNotices { return name == IslandPermissionMailbox.codexNoticeName }
            let suffix = self == .invocations && name.hasSuffix(".settings.json") ? ".settings.json" : ".json"
            guard name.hasSuffix(suffix), let id = UUID(uuidString:String(name.dropLast(suffix.count))) else { return false }
            return name == id.uuidString + suffix
        }

        func originalName(_ name: String) -> String? {
            if ownsName(name) { return name }
            let prefix = ".adb-retiring-"
            guard name.hasPrefix(prefix) else { return nil }
            let tail = name.dropFirst(prefix.count)
            guard tail.count > 37, tail.dropFirst(36).first == "-",
                  UUID(uuidString:String(tail.prefix(36))) != nil else { return nil }
            let original = String(tail.dropFirst(37))
            return ownsName(original) ? original : nil
        }

        func recordLimit(_ original: String) -> Int {
            switch self {
            case .requests, .responses: BridgePermissionKind.maximumRecordBytes
            case .invocations: original.hasSuffix(".settings.json") ? Self.settingsLimit : 4096
            case .codexNotices: 4096
            }
        }

        static let settingsLimit = 16 * 1024

        func recognizes(_ data: Data, name: String) -> Bool {
            switch self {
            case .requests: IslandPermissionMailbox.recognizesRetention(data,name:name,reply:false)
            case .responses: IslandPermissionMailbox.recognizesRetention(data,name:name,reply:true)
            case .codexNotices: IslandPermissionMailbox.recognizesCodexNotice(data,name:name)
            case .invocations:
                RespondInvocationStore.recognizesRetention(data,name:name)
                    || CodexShellInvocationStore.recognizesRetention(data,name:name)
            }
        }

    }

    struct Clock: Codable, Equatable, Sendable {
        let boot: UUID
        let tick: UInt64

        private static let bootID: UUID? = {
            var bytes = [CChar](repeating:0,count:64), count = 64
            guard sysctlbyname("kern.bootsessionuuid",&bytes,&count,nil,0) == 0,
                  count > 0, count <= bytes.count, bytes[count - 1] == 0 else { return nil }
            return bytes.withUnsafeBufferPointer {
                $0.baseAddress.flatMap { String(validatingCString:$0) }.flatMap(UUID.init(uuidString:))
            }
        }()

        static var current: Self? {
            bootID.map { .init(boot:$0,tick:clock_gettime_nsec_np(CLOCK_MONOTONIC)) }
        }
    }

    struct Publication: Sendable {
        let area: Area
        let launcher: BridgeProcessIdentity?
        init(_ area: Area, launcher: BridgeProcessIdentity? = nil) {
            self.area = area
            self.launcher = launcher
        }
    }

    private struct Origin: Codable {
        let area: String, name: String
        let directory, file: BridgeSpoolIdentity
        let clock: Clock
        let launcher: BridgeProcessIdentity?
    }
    private struct Mark: Codable {
        let clock: Clock
        let launcher: BridgeProcessIdentity?
        let digest: Data
    }

    static let attribute = "com.chenxin.AgentDashboard.respond-retention-v1"
    static let limit = 512
    static let age: TimeInterval = 86_400
    private static let ageInTicks: UInt64 = 86_400_000_000_000

    private static func digest(_ origin: Origin, data: Data) throws -> Data {
        var hash = SHA256()
        hash.update(data:try BridgeJSON.encode(origin))
        hash.update(data:data)
        return Data(hash.finalize())
    }

    static func mark(_ publication: Publication, in directory: BridgeDirectory,
                     name: String, fd: Int32, data: Data, clock: Clock? = .current) throws {
        guard publication.area.ownsName(name) else { throw BridgeFailure.badConfiguration }
        guard let clock else { throw BridgeFailure.io }
        let origin = Origin(area:publication.area.rawValue,name:name,directory:try directory.identity(),
                            file:try BridgeDirectory.identity(of:fd),clock:clock,launcher:publication.launcher)
        let digest = try digest(origin,data:data)
        let mark = try BridgeJSON.encode(Mark(clock:clock,launcher:origin.launcher,digest:digest))
        // A file the reader cannot prove it owns must not become a new
        // Respond publication. Let the client retain its native prompt.
        guard mark.withUnsafeBytes({ fsetxattr(fd,attribute,$0.baseAddress,$0.count,0,XATTR_CREATE) }) == 0
        else { throw BridgeFailure.io }
    }

    static func owns(_ file: BridgeDirectory.File, name: String, area: Area, parent: BridgeSpoolIdentity) -> Bool {
        ownedMark(file,name:name,area:area,parent:parent) != nil
    }

    private static func ownedMark(_ file: BridgeDirectory.File, name: String, area: Area,
                                  parent: BridgeSpoolIdentity) -> Mark? {
        guard let bytes = file.retention, let mark = try? BridgeJSON.decode(Mark.self,bytes), mark.clock.tick > 0
        else { return nil }
        let origin = Origin(area:area.rawValue,name:name,directory:parent,file:file.identity,
                            clock:mark.clock,launcher:mark.launcher)
        guard (try? digest(origin,data:file.data)) == mark.digest,
              area.recognizes(file.data,name:name) else { return nil }
        return mark
    }

    private static func expired(_ file: BridgeDirectory.File, name: String, area: Area,
                                parent: BridgeSpoolIdentity, now: Date, clock: Clock) -> Bool {
        guard now.timeIntervalSince(file.modified) > age,
              now.timeIntervalSince1970 - (Double(file.identity.born) + Double(file.identity.nanos)/1e9) > age,
              let mark = ownedMark(file,name:name,area:area,parent:parent),
              mark.clock.boot != clock.boot || (clock.tick > mark.clock.tick && clock.tick - mark.clock.tick > ageInTicks)
        else { return false }
        if let launcher = mark.launcher {
            // The CLI can retain its --settings path after its permit expires.
            // If identity is hidden and the PID exists, leave the file alone.
            if let current = BridgeProcessIdentity.running(launcher.pid) { return current != launcher }
            return kill(launcher.pid,0) != 0 && errno == ESRCH
        }
        return true
    }

    private struct Scan: Sendable {
        let directory: BridgeDirectory
        var cursor: BridgeDirectory.Cursor?
    }
    private let scans = Mutex<[Area:Scan]>([:])

    /// Resume the bounded inventory at the next hourly pass. Never let a
    /// prefix of unknown files permanently hide the later owned files.
    func prune(in root: BridgeDirectory, now: Date, clock: Clock? = .current,
               revalidate: () throws -> Void) -> Int {
        guard let clock else { return 0 }
        return scans.withLock { scans in
            var removed = 0
            for area in Area.allCases {
                do {
                    try revalidate()
                    var scan: Scan
                    if let pinned = scans[area] {
                        scan = pinned
                    } else {
                        scan = try .init(directory:root.child(area.rawValue,privateMode:true))
                    }
                    try root.checkPrivateChild(area.rawValue,held:scan.directory)
                    let identity = try scan.directory.identity()
                    let cursor = try scan.cursor ?? scan.directory.cursor()
                    let batch = cursor.next(upTo:128)
                    scan.cursor = batch.finished ? nil : cursor
                    scans[area] = scan

                    for name in batch.names {
                        guard let original = area.originalName(name) else { continue }
                        do {
                            guard let file = try scan.directory.read(name,limit:area.recordLimit(original),readRetention:true),
                                  Self.expired(file,name:original,area:area,parent:identity,now:now,clock:clock) else { continue }
                            // Share the short lock used by publishers and head decisions.
                            let queue = try root.lock(IslandPermissionMailbox.queueLockName)
                            defer { withExtendedLifetime(queue) {} }
                            let held = ".adb-retiring-" + UUID().uuidString + "-" + original
                            try scan.directory.retire(name,as:held,previous:file) {
                                try revalidate()
                                try root.checkPrivateChild(area.rawValue,held:scan.directory)
                                try queue.check(in:root)
                            }
                            removed += 1
                        } catch { continue }
                    }
                } catch { continue }  // Retention never disconnects the reader.
            }
            return removed
        }
    }
}
