import Darwin
import Foundation

/// Private launch authorization, distinct from client identity and from an
/// explicit answer. The current qualification caller is a separate test tool.
package struct RespondInvocationStore: Sendable {
    private static let subdirectory = "respond-invocations"
    private static let limit = 4096
    private static let second: UInt64 = 1_000_000_000
    private static let maximumLifetime = 600
    private let path: String
    private let root, directory: BridgeDirectory

    package struct Permit: Codable, Equatable, Sendable {
        fileprivate let v: Int
        package let id: UUID
        fileprivate let cliVersion: String
        package let launcher: BridgeProcessIdentity
        package let session: UUID
        package let readerOwner: UUID?
        fileprivate let scope: RespondTool?
        package let planDirectory: RespondPlanDirectory?
        fileprivate let issued: UInt64
        package let expires: UInt64

        package var fileName: String { id.uuidString + ".json" }

        fileprivate var tool: RespondTool { scope ?? .write }

        fileprivate var valid: Bool {
            ((v == 1 && scope == nil && planDirectory == nil)
                || (v == 2 && scope == .question && planDirectory == nil)
                || (v == 3 && scope == .plan && planDirectory != nil)) && cliVersion == RespondClientIdentity.claudeVersion && launcher.valid
                && issued > 0 && issued < expires
                && expires - issued <= UInt64(RespondInvocationStore.maximumLifetime)*RespondInvocationStore.second
        }

        fileprivate func active(at time: UInt64) -> Bool { valid && issued <= time && time < expires }
    }

    package struct Grant: Equatable, Sendable {
        package let permit: Permit
        fileprivate let directoryIdentity, fileIdentity: BridgeSpoolIdentity
        fileprivate let originalBytes: Data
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
                         tool: RespondTool = .write, planDirectory: RespondPlanDirectory? = nil) throws -> Permit {
        guard (tool == .plan) == (planDirectory != nil),
              (1...Self.maximumLifetime).contains(lifetimeSeconds),
              let launcher = BridgeProcessIdentity.running(getppid()),
              !RespondClientIdentity.matchesRunningProcess(launcher),
              RespondClientIdentity.matchesExecutable(executable),
              launcher.pid == getppid(), BridgeProcessIdentity.running(launcher.pid) == launcher
        else { throw BridgeFailure.unowned }
        let issued = Self.now()
        let (expires, overflow) = issued.addingReportingOverflow(UInt64(lifetimeSeconds)*Self.second)
        guard issued > 0, !overflow else { throw BridgeFailure.badConfiguration }
        let version = switch tool { case .write: 1; case .question: 2; case .plan: 3 }
        let permit = Permit(v:version,id:UUID(),cliVersion:RespondClientIdentity.claudeVersion,
                            launcher:launcher,session:session,readerOwner:readerOwner,scope:tool == .write ? nil : tool,
                            planDirectory:planDirectory,issued:issued,expires:expires)
        try checkDirectory()
        try directory.put(BridgeJSON.encode(permit),name:permit.fileName,
                          retention:readerOwner == nil ? nil : .init(.invocations,launcher:launcher))
        return permit
    }

    package func writeSettings(for permit: Permit, using hook: URL) throws {
        guard hook.isFileURL, permit.readerOwner != nil, permit.active(at:Self.now()) else { throw BridgeFailure.unowned }
        try checkDirectory()
        let command = "exec " + [hook.path,permit.tool.entry,path,permit.id.uuidString]
            .map(RespondWriteLaunch.quote).joined(separator:" ")
        let config = ["hooks":["PermissionRequest":[["matcher":permit.tool.rawValue,"hooks":[
            ["type":"command","command":command,"timeout":RespondWriteLaunch.hookSeconds]
        ]]]]] as [String:Any]
        let data = try JSONSerialization.data(withJSONObject:config,options:.sortedKeys)
        guard data.count <= RespondRetention.Area.settingsLimit else { throw BridgeFailure.tooLarge }
        try directory.put(data,name:RespondWriteLaunch.settingsName(permit.session),
                          retention:.init(.invocations,launcher:permit.launcher))
    }

    static func recognizesRetention(_ data: Data, name: String) -> Bool {
        if !name.hasSuffix(".settings.json") {
            guard let permit = try? BridgeJSON.decode(Permit.self,data) else { return false }
            return permit.fileName == name && permit.valid && permit.readerOwner != nil
        }
        guard let settings = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              settings.count == 1, let hooks = settings["hooks"] as? [String:Any], hooks.count == 1,
              let rows = hooks["PermissionRequest"] as? [[String:Any]], rows.count == 1, rows[0].count == 2,
              let matcher = rows[0]["matcher"] as? String, let tool = RespondTool(rawValue:matcher),
              let actions = rows[0]["hooks"] as? [[String:Any]], actions.count == 1, actions[0].count == 3,
              actions[0]["type"] as? String == "command", actions[0]["timeout"] as? Int == RespondWriteLaunch.hookSeconds,
              let command = actions[0]["command"] as? String,
              RespondWriteLaunch.recognizesSettingsCommand(command,tool:tool)
        else { return false }
        return true
    }

    private func fileName(_ id: UUID) -> String { id.uuidString + ".json" }

    /// A valid signature alone cannot authorize a different invocation.
    package func authorize(id: UUID, sessionID: String, tool: RespondTool = .write) throws -> Grant? {
        try checkDirectory()
        let name = fileName(id)
        guard let file = try directory.read(name,limit:Self.limit),
              let permit = try? BridgeJSON.decode(Permit.self,file.data), permit.id == id,
              permit.active(at:Self.now()), permit.tool == tool, permit.launcher.pid == getppid(),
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
        return .init(permit:permit,directoryIdentity:directoryIdentity,fileIdentity:file.identity,originalBytes:file.data)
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
        return true
    }

    /// Validate again before publishing a later decision, against the same
    /// record that was accepted, not a new record with the same name.
    package func stillAuthorized(_ grant: Grant, sessionID: String) throws -> Bool {
        try authorize(id:grant.permit.id,sessionID:sessionID,tool:grant.permit.tool) == grant
    }
}
