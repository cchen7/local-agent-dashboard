import Foundation
import Synchronization

/// Versions distinguish disposable request kinds. Older QA readers reject
/// kinds they do not recognize instead of presenting them as Write.
package enum BridgePermissionKind: Int, Sendable {
    case writeFixture = 1
    case questionFixture = 2
    case planFixture = 3
    case respondWrite = 4
}

package enum BridgePermissionLane: Sendable {
    case fixture, respond

    fileprivate func supports(_ kind: BridgePermissionKind) -> Bool {
        self == .respond ? kind == .respondWrite : kind != .respondWrite
    }
}

/// Requests for the isolated fixtures and the separately opted-in Write lane.
package struct BridgePermissionRequest: Codable, Equatable, Sendable {
    package let v: Int
    package let id: UUID
    package let heartbeatOwner: UUID
    package let sessionID: String
    package let issued, expires: Date
    package let writePreview: RespondWritePreview?

    package var kind: BridgePermissionKind? { .init(rawValue:v) }

    fileprivate var valid: Bool {
        kind != nil && BridgeEvent.validID(sessionID) && issued < expires
            && expires.timeIntervalSince(issued) <= 120
            && (kind == .respondWrite ? writePreview?.valid == true : writePreview == nil)
    }

    fileprivate func isCurrent(at now: Date) -> Bool { valid && issued <= now && now < expires }

    fileprivate var name: String { id.uuidString + ".json" }
}

package enum BridgePermissionDecision: Equatable, Sendable {
    case allowOnce
    case deny(String?)
    case answerQuestion([IslandQuestionFixture.Selection])
    case approvePlan(IslandPlanFixture.Mode)
    case planFeedback(String)
    case release

    fileprivate func supports(_ kind: BridgePermissionKind) -> Bool {
        switch self {
        case .allowOnce, .deny: kind == .writeFixture || kind == .respondWrite
        case .answerQuestion(let selections): kind == .questionFixture
            && IslandQuestionFixture.answers(selections, for:IslandQuestionFixture.questions) != nil
        case .approvePlan: kind == .planFixture
        case .planFeedback(let text): kind == .planFixture && IslandPlanFixture.acceptsFeedback(text)
        case .release: true
        }
    }
}

private struct PermissionResponse: Codable {
    enum Action: String, Codable { case allowOnce, deny, answerQuestion, approvePlan, planFeedback, release }
    let v: Int
    let requestID, heartbeatOwner: UUID
    let action: Action
    let reason: String?
    let selections: [IslandQuestionFixture.Selection]?
    let mode: IslandPlanFixture.Mode?

    func decision(for request: BridgePermissionRequest) -> BridgePermissionDecision? {
        guard v == request.v, let kind = request.kind else { return nil }
        return decision(in:kind)
    }

    func decision(in kind: BridgePermissionKind) -> BridgePermissionDecision? {
        let answer: BridgePermissionDecision
        switch action {
        case .allowOnce:
            guard reason == nil, selections == nil, mode == nil else { return nil }
            answer = .allowOnce
        case .deny:
            guard selections == nil, mode == nil, reason.map({ $0.utf8.count <= 1024 }) != false else { return nil }
            answer = .deny(reason.map(SecretMasker.mask))
        case .answerQuestion:
            guard reason == nil, mode == nil, let selections else { return nil }
            answer = .answerQuestion(selections)
        case .approvePlan:
            guard reason == nil, selections == nil, let mode else { return nil }
            answer = .approvePlan(mode)
        case .planFeedback:
            guard selections == nil, mode == nil, let reason else { return nil }
            answer = .planFeedback(reason)
        case .release:
            guard reason == nil, selections == nil, mode == nil else { return nil }
            answer = .release
        }
        return answer.supports(kind) ? answer : nil
    }
}

package struct IslandPermissionMailbox: Sendable {
    private let endpoint = UUID()
    private let path: URL
    private let root, requests, responses: BridgeDirectory
    private let scoped: Bool
    private let lane: BridgePermissionLane
    static let queueLockName = "permission-queue-lock"

    package init(directory: URL, lane: BridgePermissionLane = .fixture) throws {
        try self.init(directory:directory,root:BridgeDirectory.anchor(directory,privateMode:true),lane:lane)
    }

    package init(directory: URL, root: BridgeDirectory, scoped: Bool = false, lane: BridgePermissionLane = .fixture) throws {
        path = directory
        self.root = root
        self.scoped = scoped
        self.lane = lane
        requests = try root.child("requests",privateMode:true)
        responses = try root.child("responses",privateMode:true)
    }

    static func recognizesRetention(_ data: Data, name: String, reply: Bool) -> Bool {
        if reply {
            guard let response = try? BridgeJSON.decode(PermissionResponse.self,data) else { return false }
            return response.v == BridgePermissionKind.respondWrite.rawValue
                && response.requestID.uuidString + ".json" == name && response.decision(in:.respondWrite) != nil
        }
        guard let request = try? BridgeJSON.decode(BridgePermissionRequest.self,data) else { return false }
        return request.kind == .respondWrite && request.valid && request.name == name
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
              try root.hasActiveLock(Self.leaseName(owner,lane:lane))
        else { return nil }
        return owner
    }

    /// A new reader's global lock cannot vouch for a previous heartbeat.
    static func leaseName(_ owner: UUID, lane: BridgePermissionLane = .fixture) -> String {
        (lane == .respond ? "respond-reader-" : "permission-reader-") + owner.uuidString + ".lock"
    }

    package func currentRespondOwner() throws -> UUID? {
        guard lane == .respond else { return nil }
        try checkNames()
        return try liveOwner(at:.now)
    }

    package func open(sessionID: String, islandSeconds: Int, hookSeconds: Int,
                      kind: BridgePermissionKind = .writeFixture, writePreview: RespondWritePreview? = nil,
                      expectedOwner: UUID? = nil, now: Date = .now, instant: ContinuousClock.Instant = .now) throws -> Pending? {
        guard lane.supports(kind), BridgeEvent.validID(sessionID), (1...120).contains(islandSeconds), hookSeconds > 5,
              kind == .respondWrite ? writePreview?.valid == true && expectedOwner != nil : writePreview == nil
        else { return nil }
        try checkNames()
        let queueLock = try root.lock(Self.queueLockName)
        defer { withExtendedLifetime(queueLock) {} }
        try checkNames()
        guard let owner = try liveOwner(at:now), expectedOwner == nil || owner == expectedOwner else { return nil }
        let duration = min(islandSeconds,hookSeconds-5)
        let request = BridgePermissionRequest(v:kind.rawValue,id:UUID(),heartbeatOwner:owner,sessionID:sessionID,
                                              issued:now,expires:now.addingTimeInterval(Double(duration)),writePreview:writePreview)
        let data = try BridgeJSON.encode(request)
        guard data.count <= 4096 else { throw BridgeFailure.tooLarge }
        try queueLock.check(in:root)
        try requests.put(data,name:request.name,retention:kind == .respondWrite ? .init(.requests) : nil)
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
              let decision = response.decision(for:request),
              decision != .allowOnce || request.writePreview?.truncated != true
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
        let names = try requests.names(upTo:129)
        // Never answer using a partial inventory as evidence of the head.
        guard names.count <= 128 else { throw BridgeFailure.tooLarge }
        return names.sorted().compactMap { name in
            guard name.hasSuffix(".json"), UUID(uuidString:String(name.dropLast(5))) != nil,
                  let file = try? requests.read(name,limit:4096),
                  let request = try? BridgeJSON.decode(BridgePermissionRequest.self,file.data),
                  request.name == name, request.heartbeatOwner == owner, request.isCurrent(at:now),
                  let kind = request.kind, lane.supports(kind)
            else { return nil }
            return request
        }
    }

    package func answer(_ request: BridgePermissionRequest, decision: BridgePermissionDecision,
                        owner: UUID, lease: BridgeDirectory.Lock, oldestOnly: Bool = false,
                        now: Date = .now) throws {
        try checkNames()
        // Share the publication lock when acting on a displayed head. A
        // delayed refresh must not approve while an earlier request is already queued.
        let queueLock = oldestOnly ? try root.lock(Self.queueLockName) : nil
        defer { withExtendedLifetime(queueLock) {} }
        try checkNames()
        try lease.check(in:root)
        guard request.heartbeatOwner == owner, request.isCurrent(at:now), try liveOwner(at:now) == owner,
              let pending = try requests.read(request.name,limit:4096),
              try BridgeJSON.decode(BridgePermissionRequest.self,pending.data) == request
        else { throw BridgeFailure.changed }
        guard let kind = request.kind, lane.supports(kind), decision.supports(kind),
              decision != .allowOnce || request.writePreview?.truncated != true else { throw BridgeFailure.badConfiguration }
        if oldestOnly {
            let head = try list(owner:owner,lease:lease,now:now).min {
                if $0.issued != $1.issued { return $0.issued < $1.issued }
                return $0.id.uuidString < $1.id.uuidString
            }
            guard head == request else { throw BridgeFailure.changed }
        }
        let action: PermissionResponse.Action
        var reason: String?, selections: [IslandQuestionFixture.Selection]?, mode: IslandPlanFixture.Mode?
        switch decision {
        case .allowOnce: action = .allowOnce
        case .release: action = .release
        case .answerQuestion(let answer): action = .answerQuestion; selections = answer
        case .approvePlan(let selection): action = .approvePlan; mode = selection
        case .planFeedback(let text): action = .planFeedback; reason = text
        case .deny(let input):
            guard input.map({ $0.utf8.count <= 1024 }) != false else { throw BridgeFailure.tooLarge }
            action = .deny; reason = input.map(SecretMasker.mask)
            guard reason.map({ $0.utf8.count <= 1024 }) != false else { throw BridgeFailure.tooLarge }
        }
        let data = try BridgeJSON.encode(PermissionResponse(v:request.v,requestID:request.id,heartbeatOwner:owner,
                                                            action:action,reason:reason,selections:selections,mode:mode))
        guard data.count <= 4096 else { throw BridgeFailure.tooLarge }
        try queueLock?.check(in:root)
        try responses.put(data,name:request.name,retention:kind == .respondWrite ? .init(.responses) : nil)
    }
}
