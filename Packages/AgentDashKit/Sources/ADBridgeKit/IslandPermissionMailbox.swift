import Foundation
import Synchronization

/// This transport is exercised by the developer-only permission fixture.
/// The ordinary hook has no blocking entry point.
package struct BridgePermissionRequest: Codable, Equatable, Sendable {
    package let v: Int
    package let id: UUID
    package let heartbeatOwner: UUID
    package let sessionID: String
    package let issued, expires: Date

    fileprivate func isCurrent(at now: Date) -> Bool {
        v == 1 && BridgeEvent.validID(sessionID) && issued <= now && now < expires
            && expires.timeIntervalSince(issued) <= 120
    }

    fileprivate var name: String { id.uuidString + ".json" }
}

package enum BridgePermissionDecision: Equatable, Sendable {
    case allowOnce
    case deny(String?)
    case release
}

private struct PermissionResponse: Codable {
    enum Action: String, Codable { case allowOnce, deny, release }
    let v: Int
    let requestID, heartbeatOwner: UUID
    let action: Action
    let reason: String?

    var decision: BridgePermissionDecision? {
        guard v == 1 else { return nil }
        switch action {
        case .allowOnce: return reason == nil ? .allowOnce : nil
        case .deny:
            guard reason.map({ $0.utf8.count <= 1024 }) != false else { return nil }
            return .deny(reason.map(SecretMasker.mask))
        case .release: return reason == nil ? .release : nil
        }
    }
}

package struct IslandPermissionMailbox: Sendable {
    private let endpoint = UUID()
    private let path: URL
    private let root, requests, responses: BridgeDirectory
    private let scoped: Bool

    package init(directory: URL) throws {
        try self.init(directory:directory,root:BridgeDirectory.anchor(directory,privateMode:true))
    }

    package init(directory: URL, root: BridgeDirectory, scoped: Bool = false) throws {
        path = directory
        self.root = root
        self.scoped = scoped
        requests = try root.child("requests",privateMode:true)
        responses = try root.child("responses",privateMode:true)
    }

    /// Keep a private monotonic deadline; wall-clock metadata is only
    /// for the reader, and cannot extend the hook wait.
    package final class Pending: Sendable {
        package let request: BridgePermissionRequest
        package let deadline: ContinuousClock.Instant
        fileprivate let encoded: Data
        fileprivate let endpoint: UUID
        fileprivate let finished = Mutex(false)

        fileprivate init(request: BridgePermissionRequest, deadline: ContinuousClock.Instant, encoded: Data, endpoint: UUID) {
            self.request = request; self.deadline = deadline; self.encoded = encoded; self.endpoint = endpoint
        }
    }

    package enum Poll: Equatable, Sendable {
        case waiting
        case decided(BridgePermissionDecision)
        case released
    }

    private func checkNames() throws {
        if scoped {
            // A selected security scope grants this directory, not access
            // to open each ancestor while revalidating its identity.
            try root.checkPath(path.path)
        } else {
            guard try BridgeDirectory.anchor(path,privateMode:true).identity() == root.identity()
            else { throw BridgeFailure.changed }
        }
        try root.checkPrivateChild("requests",held:requests)
        try root.checkPrivateChild("responses",held:responses)
    }

    private func liveOwner(at now: Date) throws -> UUID? {
        guard let pulse = try root.read("heartbeat",limit:64),
              (0...5).contains(now.timeIntervalSince(pulse.modified)),
              let token = String(data:pulse.data,encoding:.utf8),
              let owner = UUID(uuidString:token),
              try root.hasActiveLock(Self.leaseName(owner))
        else { return nil }
        return owner
    }

    /// A new reader's global lock cannot vouch for a previous heartbeat.
    static func leaseName(_ owner: UUID) -> String { "permission-reader-" + owner.uuidString + ".lock" }

    package func open(sessionID: String, islandSeconds: Int, hookSeconds: Int,
                      now: Date = .now, instant: ContinuousClock.Instant = .now) throws -> Pending? {
        guard BridgeEvent.validID(sessionID), (1...120).contains(islandSeconds), hookSeconds > 5 else { return nil }
        try checkNames()
        guard let owner = try liveOwner(at:now) else { return nil }
        let duration = min(islandSeconds,hookSeconds-5)
        let request = BridgePermissionRequest(v:1,id:UUID(),heartbeatOwner:owner,sessionID:sessionID,
                                              issued:now,expires:now.addingTimeInterval(Double(duration)))
        let data = try BridgeJSON.encode(request)
        try requests.put(data,name:request.name)
        return Pending(request:request,deadline:instant + .seconds(duration),encoded:data,endpoint:endpoint)
    }

    package func poll(_ pending: Pending, now: Date = .now, instant: ContinuousClock.Instant = .now) -> Poll {
        guard pending.endpoint == endpoint else { return .released }
        return pending.finished.withLock { finished in
            guard !finished else { return .released }
            let result = (try? next(pending,now:now,instant:instant)) ?? .released
            if result != .waiting { finished = true }
            return result
        }
    }

    private func next(_ pending: Pending, now: Date, instant: ContinuousClock.Instant) throws -> Poll {
        let request = pending.request
        guard instant < pending.deadline else { return .released }
        try checkNames()
        guard try liveOwner(at:now) == request.heartbeatOwner,
              try requests.read(request.name,limit:4096)?.data == pending.encoded
        else { return .released }
        guard let file = try responses.read(request.name,limit:4096) else { return .waiting }
        let response = try BridgeJSON.decode(PermissionResponse.self,file.data)
        guard response.requestID == request.id, response.heartbeatOwner == request.heartbeatOwner,
              let decision = response.decision
        else { return .released }
        try responses.remove(request.name,previous:file)
        // A replaced scope, changed owner or elapsed deadline never
        // produces an answer, even after consuming a matching file.
        try checkNames()
        guard try requests.read(request.name,limit:4096)?.data == pending.encoded,
              try liveOwner(at:.now) == request.heartbeatOwner, ContinuousClock.now < pending.deadline
        else { return .released }
        return decision == .release ? .released : .decided(decision)
    }

    package func discard(_ pending: Pending) throws {
        guard pending.endpoint == endpoint else { throw BridgeFailure.changed }
        try pending.finished.withLock { finished in
            finished = true
            let request = pending.request
            try checkNames()
            if let file = try requests.read(request.name,limit:4096), file.data == pending.encoded {
                try requests.remove(request.name,previous:file)
            }
        }
    }

    package func list(owner: UUID, lease: BridgeDirectory.Lock, now: Date = .now) throws -> [BridgePermissionRequest] {
        try checkNames()
        try lease.check(in:root)
        guard try liveOwner(at:now) == owner else { return [] }
        return try requests.names(upTo:128).sorted().compactMap { name in
            guard name.hasSuffix(".json"), UUID(uuidString:String(name.dropLast(5))) != nil,
                  let file = try? requests.read(name,limit:4096),
                  let request = try? BridgeJSON.decode(BridgePermissionRequest.self,file.data),
                  request.name == name, request.heartbeatOwner == owner, request.isCurrent(at:now)
            else { return nil }
            return request
        }
    }

    package func answer(_ request: BridgePermissionRequest, decision: BridgePermissionDecision,
                        owner: UUID, lease: BridgeDirectory.Lock, now: Date = .now) throws {
        try checkNames()
        try lease.check(in:root)
        guard request.heartbeatOwner == owner, request.isCurrent(at:now), try liveOwner(at:now) == owner,
              let pending = try requests.read(request.name,limit:4096),
              try BridgeJSON.decode(BridgePermissionRequest.self,pending.data) == request
        else { throw BridgeFailure.changed }
        let action: PermissionResponse.Action, reason: String?
        switch decision {
        case .allowOnce: action = .allowOnce; reason = nil
        case .release: action = .release; reason = nil
        case .deny(let input):
            guard input.map({ $0.utf8.count <= 1024 }) != false else { throw BridgeFailure.tooLarge }
            action = .deny; reason = input.map(SecretMasker.mask)
            guard reason.map({ $0.utf8.count <= 1024 }) != false else { throw BridgeFailure.tooLarge }
        }
        let data = try BridgeJSON.encode(PermissionResponse(v:1,requestID:request.id,heartbeatOwner:owner,
                                                            action:action,reason:reason))
        guard data.count <= 4096 else { throw BridgeFailure.tooLarge }
        try responses.put(data,name:request.name)
    }
}
