import CryptoKit
import Darwin
import Foundation

/// Private launch authorization, distinct from client identity and from an
/// explicit answer.
package struct RespondInvocationStore: Sendable {
    private static let subdirectory = "respond-invocations"
    private static let limit = 4096
    private static let second: UInt64 = 1_000_000_000
    private static let maximumLifetime = 600
    private let path: String
    private let root, directory: BridgeDirectory

    fileprivate struct Timing: Codable, Equatable, Sendable {
        let timeout: RespondReviewTimeout
        let settingsIdentity: BridgeSpoolIdentity
        let settingsDigest: Data
    }

    package struct Permit: Codable, Equatable, Sendable {
        fileprivate let v: Int
        package let id: UUID
        fileprivate let cliVersion: String
        package let launcher: BridgeProcessIdentity
        package let session: UUID
        package let readerOwner: UUID?
        fileprivate let scope: RespondTool?
        package let planDirectory: RespondPlanDirectory?
        fileprivate let timing: Timing?
        fileprivate let issued: UInt64
        package let expires: UInt64

        package var fileName: String { id.uuidString + ".json" }
        package var reviewTimeout: RespondReviewTimeout { timing?.timeout ?? .standard }

        fileprivate var tool: RespondTool { scope ?? .write }

        fileprivate var valid: Bool {
            let validScope = switch v {
            case 1: timing == nil && scope == nil && planDirectory == nil
            case 2: timing == nil && scope == .question && planDirectory == nil
            case 3: timing == nil && scope == .plan && planDirectory != nil
            case 4: timing?.settingsDigest.count == 32 && readerOwner != nil && scope != nil
                    && (scope == .plan) == (planDirectory != nil)
            default: false
            }
            return validScope && cliVersion == RespondClientIdentity.claudeVersion && launcher.valid
                && issued > 0 && issued < expires
                && expires - issued <= UInt64(RespondInvocationStore.maximumLifetime)*RespondInvocationStore.second
        }

        fileprivate func active(at time: UInt64) -> Bool { valid && issued <= time && time < expires }
    }

    package struct Grant: Equatable, Sendable {
        package let permit: Permit
        fileprivate let directoryIdentity, fileIdentity: BridgeSpoolIdentity
        fileprivate let originalBytes: Data
        fileprivate let settingsBytes: Data?
    }

    package init(root url: URL, preparing: Bool = false) throws {
        let root = try BridgeDirectory.anchor(url,privateMode:true)
        path = url.path
        self.root = root
        directory = try root.child(Self.subdirectory,create:preparing,privateMode:true)
        try checkDirectory()
    }

    private func checkDirectory() throws {
        try root.checkPath(path)
        try root.checkPrivateChild(Self.subdirectory,held:directory)
    }

    private static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC) }

    /// Called by explicit preparation, while its parent is still the shell
    /// that will exec the requested image. This does not start any process.
    package func prepare(executable: URL, session: UUID, lifetimeSeconds: Int, readerOwner: UUID? = nil,
                         tool: RespondTool = .write, planDirectory: RespondPlanDirectory? = nil,
                         hook: URL? = nil, reviewTimeout: RespondReviewTimeout? = nil) throws -> Permit {
        guard (tool == .plan) == (planDirectory != nil),
              hook == nil || (hook?.isFileURL == true && readerOwner != nil),
              reviewTimeout == nil || hook != nil,
              (1...Self.maximumLifetime).contains(lifetimeSeconds),
              let launcher = BridgeProcessIdentity.running(getppid()),
              !RespondClientIdentity.matchesRunningProcess(launcher),
              RespondClientIdentity.matchesExecutable(executable),
              launcher.pid == getppid(), BridgeProcessIdentity.running(launcher.pid) == launcher
        else { throw BridgeFailure.unowned }
        let issued = Self.now()
        let (expires, overflow) = issued.addingReportingOverflow(UInt64(lifetimeSeconds)*Self.second)
        guard issued > 0, !overflow else { throw BridgeFailure.badConfiguration }
        let id = UUID()
        var timing: Timing?
        if let hook {
            let timeout = reviewTimeout ?? .standard
            let data = try settingsData(hook:hook,tool:tool,id:id,timeout:timeout)
            try checkDirectory()
            let identity = try directory.put(data,name:RespondWriteLaunch.settingsName(session),
                                             retention:.init(.invocations,launcher:launcher))
            // Pin the original publication via its open descriptor. A
            // replacement before the first callback must also fail.
            timing = .init(timeout:timeout,settingsIdentity:identity,settingsDigest:Self.digest(data))
        }
        let version = if timing != nil { 4 } else { switch tool { case .write: 1; case .question: 2; case .plan: 3 } }
        let permit = Permit(v:version,id:id,cliVersion:RespondClientIdentity.claudeVersion,
                            launcher:launcher,session:session,readerOwner:readerOwner,scope:version == 1 ? nil : tool,
                            planDirectory:planDirectory,timing:timing,issued:issued,expires:expires)
        guard permit.active(at:Self.now()) else { throw BridgeFailure.unowned }
        try checkDirectory()
        try directory.put(BridgeJSON.encode(permit),name:permit.fileName,
                          retention:readerOwner == nil ? nil : .init(.invocations,launcher:launcher))
        return permit
    }

    private func settingsData(hook: URL, tool: RespondTool, id: UUID, timeout: RespondReviewTimeout) throws -> Data {
        let command = "exec " + [hook.path,tool.boundEntry,path,id.uuidString]
            .map(RespondWriteLaunch.quote).joined(separator:" ")
        let config = ["hooks":["PermissionRequest":[["matcher":tool.rawValue,"hooks":[
            ["type":"command","command":command,"timeout":timeout.hookSeconds]
        ]]]]] as [String:Any]
        let data = try JSONSerialization.data(withJSONObject:config,options:.sortedKeys)
        guard data.count <= RespondRetention.Area.settingsLimit else { throw BridgeFailure.tooLarge }
        return data
    }

    private static func digest(_ data: Data) -> Data { Data(SHA256.hash(data:data)) }

    private struct Settings {
        let tool: RespondTool
        let hookSeconds: Int
        let spool: String
        let permitID: UUID
        let bound: Bool

        init?(_ data: Data) {
            guard let settings = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                  settings.count == 1, let hooks = settings["hooks"] as? [String:Any], hooks.count == 1,
                  let rows = hooks["PermissionRequest"] as? [[String:Any]], rows.count == 1, rows[0].count == 2,
                  let matcher = rows[0]["matcher"] as? String, let tool = RespondTool(rawValue:matcher),
                  let actions = rows[0]["hooks"] as? [[String:Any]], actions.count == 1, actions[0].count == 3,
                  actions[0]["type"] as? String == "command", let hookSeconds = actions[0]["timeout"] as? Int,
                  RespondReviewTimeout.allCases.contains(where:{ $0.hookSeconds == hookSeconds }),
                  let command = actions[0]["command"] as? String,
                  let target = RespondWriteLaunch.settingsCommandTarget(command,tool:tool),
                  target.bound || hookSeconds == RespondReviewTimeout.standard.hookSeconds
            else { return nil }
            self.tool = tool
            self.hookSeconds = hookSeconds
            spool = target.spool
            permitID = target.id
            bound = target.bound
        }
    }

    static func recognizesRetention(_ data: Data, name: String) -> Bool {
        if !name.hasSuffix(".settings.json") {
            guard let permit = try? BridgeJSON.decode(Permit.self,data) else { return false }
            return permit.fileName == name && permit.valid && permit.readerOwner != nil
        }
        return Settings(data) != nil
    }

    private func fileName(_ id: UUID) -> String { id.uuidString + ".json" }

    private func settingsFile(for permit: Permit) throws -> BridgeDirectory.File? {
        try directory.read(RespondWriteLaunch.settingsName(permit.session),limit:RespondRetention.Area.settingsLimit)
    }

    /// A valid signature alone cannot authorize a different invocation.
    package func authorize(id: UUID, sessionID: String, tool: RespondTool = .write, bound: Bool = false) throws -> Grant? {
        try checkDirectory()
        let name = fileName(id)
        guard let file = try directory.read(name,limit:Self.limit),
              let permit = try? BridgeJSON.decode(Permit.self,file.data), permit.id == id,
              permit.active(at:Self.now()), permit.tool == tool, (permit.timing != nil) == bound,
              permit.launcher.pid == getppid(),
              sessionID.utf8.elementsEqual(permit.session.uuidString.lowercased().utf8),
              RespondClientIdentity.directCaller() == permit.launcher
        else { return nil }
        // Signature validation can take time. Recheck the still-live original
        // private record after that validation, without refreshing its lifetime.
        try checkDirectory()
        let directoryIdentity = try directory.identity()
        guard let latest = try directory.read(name,limit:Self.limit),
              latest.identity == file.identity, latest.data == file.data,
              permit.active(at:Self.now()), permit.launcher.pid == getppid(),
              BridgeProcessIdentity.running(permit.launcher.pid) == permit.launcher else { return nil }
        var settingsBytes: Data?
        if let timing = permit.timing {
            guard let original = try settingsFile(for:permit), original.identity == timing.settingsIdentity,
                  Self.digest(original.data) == timing.settingsDigest, let settings = Settings(original.data),
                  settings.bound, settings.tool == tool, settings.hookSeconds == timing.timeout.hookSeconds,
                  settings.spool.utf8.elementsEqual(path.utf8), settings.permitID == id else { return nil }
            settingsBytes = original.data
        }
        return .init(permit:permit,directoryIdentity:directoryIdentity,fileIdentity:file.identity,originalBytes:file.data,
                     settingsBytes:settingsBytes)
    }

    /// Fast recheck for a grant already authenticated in this callback.
    /// This does not substitute for validating the caller's code signature.
    package func isUnchanged(_ grant: Grant) throws -> Bool {
        try checkDirectory()
        let permit = grant.permit
        guard try directory.identity() == grant.directoryIdentity,
              let file = try directory.read(permit.fileName,limit:Self.limit),
              file.identity == grant.fileIdentity, file.data == grant.originalBytes,
              permit.active(at:Self.now()), permit.launcher.pid == getppid(),
              BridgeProcessIdentity.running(permit.launcher.pid) == permit.launcher else { return false }
        if let timing = permit.timing {
            guard let settings = try settingsFile(for:permit), settings.identity == timing.settingsIdentity,
                  settings.data == grant.settingsBytes else { return false }
        }
        return true
    }

    /// Validate again before publishing a later decision, against the same
    /// record that was accepted, not a new record with the same name.
    package func stillAuthorized(_ grant: Grant, sessionID: String) throws -> Bool {
        try authorize(id:grant.permit.id,sessionID:sessionID,tool:grant.permit.tool,bound:grant.permit.timing != nil) == grant
    }
}
