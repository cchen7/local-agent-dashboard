import CryptoKit
import Darwin
import Foundation

/// The permit has a separate schema and reader lane. An exact parent image
/// alone cannot identify the launch or session that generated a notice.
package struct CodexShellInvocationStore: Sendable {
    private static let subdirectory = "respond-invocations"
    private static let limit = 4096
    private static let lifetime: UInt64 = 600_000_000_000
    private static let maximumTurns = 32
    private let path: String
    private let root, directory: BridgeDirectory

    fileprivate struct Permit: Codable, Equatable, Sendable {
        let v: Int
        let id, owner: UUID
        let launcher: BridgeProcessIdentity
        let argumentsDigest, workspaceDigest: Data
        let issued, expires: UInt64
        var session: UUID?
        var turns: [UUID]

        var name: String { id.uuidString + ".json" }
        var valid: Bool {
            v == 5 && launcher.valid && issued > 0 && expires > issued
                && expires - issued <= CodexShellInvocationStore.lifetime
                && argumentsDigest.count == 32 && workspaceDigest.count == 32
                && turns.count <= CodexShellInvocationStore.maximumTurns
                && Set(turns).count == turns.count && (session == nil) == turns.isEmpty
        }

        func active(at time: UInt64) -> Bool { valid && issued <= time && time < expires }
    }

    package struct Grant: Sendable {
        fileprivate let permit: Permit
        fileprivate let directoryIdentity, recordIdentity: BridgeSpoolIdentity
        fileprivate let recordBytes: Data

        package var launcher: BridgeProcessIdentity { permit.launcher }
        package var owner: UUID { permit.owner }
    }

    package init(root url: URL, preparing: Bool = false) throws {
        root = try BridgeDirectory.anchor(url,privateMode:true)
        path = url.path
        directory = try root.child(Self.subdirectory,create:preparing,privateMode:true)
        try checkDirectory()
    }

    private func checkDirectory() throws {
        try root.checkPath(path)
        try root.checkPrivateChild(Self.subdirectory,held:directory)
    }

    private static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC) }
    private static func digest(_ data: Data) -> Data { Data(SHA256.hash(data:data)) }

    package func prepare(id: UUID, executable: URL, hook: URL, workspace: String) throws {
        let spool = URL(fileURLWithPath:path,isDirectory:true)
        let mailbox = try IslandPermissionMailbox(directory:spool,lane:.codexShell)
        guard let owner = try mailbox.currentRespondOwner(), workspace.hasPrefix("/"),
              workspace.utf8.count <= 4096, let launcher = BridgeProcessIdentity.running(getppid()),
              executable.path == CodexShellRegistration.executablePath,
              !RespondClientIdentity.matchesRunningProcess(launcher,client:.codexShell),
              RespondClientIdentity.matchesExecutable(executable,client:.codexShell),
              launcher.pid == getppid(), BridgeProcessIdentity.running(launcher.pid) == launcher,
              let registration = CodexShellRegistration(helper:hook,spool:spool,permit:id)
        else { throw BridgeFailure.unowned }
        let issued = Self.now()
        let (expires,overflow) = issued.addingReportingOverflow(Self.lifetime)
        guard issued > 0, !overflow else { throw BridgeFailure.badConfiguration }
        let expected = try BridgeJSON.encode(registration.launchArguments(executable:executable))
        let permit = Permit(v:5,id:id,owner:owner,launcher:launcher,
                            argumentsDigest:Self.digest(expected),workspaceDigest:Self.digest(Data(workspace.utf8)),
                            issued:issued,expires:expires,session:nil,turns:[])
        try checkDirectory()
        guard try mailbox.currentRespondOwner() == owner else { throw BridgeFailure.changed }
        try directory.put(BridgeJSON.encode(permit),name:permit.name,retention:.init(.invocations,launcher:launcher))
    }

    package func claim(id: UUID, session: UUID, turn: UUID, workspace: String, owner: UUID) throws -> Grant? {
        try checkDirectory()
        let name = id.uuidString + ".json"
        guard let file = try directory.read(name,limit:Self.limit),
              var permit = try? BridgeJSON.decode(Permit.self,file.data), permit.id == id, permit.owner == owner,
              permit.active(at:Self.now()), permit.workspaceDigest == Self.digest(Data(workspace.utf8)),
              permit.session == nil || permit.session == session,
              permit.turns.count < Self.maximumTurns, !permit.turns.contains(turn),
              try Self.matchesCaller(permit) else { return nil }

        // The native callback has a turn ID, but no tool-use ID. Never reuse
        // the same native turn as a second independent approval identity.
        let lock = try root.lock(IslandPermissionMailbox.queueLockName)
        defer { withExtendedLifetime(lock) {} }
        try checkDirectory()
        let directoryIdentity = try directory.identity()
        guard try directory.read(name,limit:Self.limit)?.identity == file.identity,
              permit.active(at:Self.now()), permit.launcher.pid == getppid(),
              BridgeProcessIdentity.running(permit.launcher.pid) == permit.launcher else { return nil }
        permit.session = session
        permit.turns.append(turn)
        let bytes = try BridgeJSON.encode(permit)
        try lock.check(in:root)
        let identity = try directory.put(bytes,name:name,existing:file,retention:.init(.invocations,launcher:permit.launcher))
        return .init(permit:permit,directoryIdentity:directoryIdentity,recordIdentity:identity,recordBytes:bytes)
    }

    package func isCurrent(_ grant: Grant) throws -> Bool {
        let permit = grant.permit
        guard permit.active(at:Self.now()) else { return false }
        try checkDirectory()
        return try directory.identity() == grant.directoryIdentity
            && directory.read(permit.name,limit:Self.limit).map {
                $0.identity == grant.recordIdentity && $0.data == grant.recordBytes
            } == true && permit.active(at:Self.now()) && permit.launcher.pid == getppid()
            && BridgeProcessIdentity.running(permit.launcher.pid) == permit.launcher
    }

    static func recognizesRetention(_ data: Data, name: String) -> Bool {
        guard let permit = try? BridgeJSON.decode(Permit.self,data) else { return false }
        return permit.valid && permit.name == name
    }

    private static func matchesCaller(_ permit: Permit) throws -> Bool {
        guard permit.launcher.pid == getppid(),
              RespondClientIdentity.directCaller(client:.codexShell) == permit.launcher,
              let args = arguments(of:permit.launcher) else { return false }
        return try digest(BridgeJSON.encode(args)) == permit.argumentsDigest
    }

    private static func arguments(of process: BridgeProcessIdentity) -> [String]? {
        var mib = [CTL_KERN,KERN_PROCARGS2,process.pid]
        var bytes = [UInt8](repeating:0,count:256 * 1024), length = bytes.count
        let count = UInt32(mib.count)
        guard bytes.withUnsafeMutableBytes({ sysctl(&mib,count,$0.baseAddress,&length,nil,0) }) == 0,
              length > MemoryLayout<Int32>.size, length <= bytes.count,
              BridgeProcessIdentity.running(process.pid) == process else { return nil }
        return parseArguments(bytes.prefix(length))
    }

    /// KERN_PROCARGS2 starts with argc and a NUL-terminated executable path,
    /// then padded argv. Stop at argc; never inspect the following environment.
    static func parseArguments(_ bytes: ArraySlice<UInt8>) -> [String]? {
        let width = MemoryLayout<Int32>.size
        guard bytes.count > width else { return nil }
        let count = bytes.prefix(width).withUnsafeBytes { $0.loadUnaligned(as:Int32.self) }
        guard (1...40).contains(count),
              let executableEnd = bytes.dropFirst(width).firstIndex(of:0) else { return nil }
        var remaining = bytes[bytes.index(after:executableEnd)...].drop(while:{ $0 == 0 })
        var args: [String] = []
        for _ in 0..<count {
            guard let end = remaining.firstIndex(of:0), let arg = String(bytes:remaining[..<end],encoding:.utf8)
            else { return nil }
            args.append(arg)
            remaining = remaining[remaining.index(after:end)...]
        }
        return args
    }
}
