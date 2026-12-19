import Foundation
import Synchronization

/// Versions distinguish disposable request kinds. Older QA readers reject
/// kinds they do not recognize instead of presenting them as Write.
package enum BridgePermissionKind: Int, Sendable {
    case writeFixture = 1
    case questionFixture = 2
    case planFixture = 3
    case respondWrite = 4
    case respondQuestion = 5
    case respondPlan = 6
    case codexShellNotice = 7

    var isRespond: Bool { self == .respondWrite || self == .respondQuestion || self == .respondPlan || self == .codexShellNotice }
    var recordLimit: Int {
        switch self {
        case .respondPlan: Self.maximumRecordBytes
        case .respondQuestion: 24 * 1024
        default: 4096
        }
    }
    static let maximumRecordBytes = 256 * 1024
}

package enum BridgePermissionLane: Equatable, Sendable {
    case fixture, respond, codexShell

    fileprivate func supports(_ kind: BridgePermissionKind) -> Bool {
        switch self {
        case .fixture: !kind.isRespond
        case .respond: kind.isRespond && kind != .codexShellNotice
        case .codexShell: kind == .codexShellNotice
        }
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
    package let questionPreview: RespondQuestionPreview?
    package let planPreview: RespondPlanPreview?
    package let sourceProcess: BridgeProcessIdentity?

    package init(v: Int, id: UUID, heartbeatOwner: UUID, sessionID: String, issued: Date, expires: Date,
                 writePreview: RespondWritePreview?, questionPreview: RespondQuestionPreview? = nil,
                 planPreview: RespondPlanPreview? = nil, sourceProcess: BridgeProcessIdentity? = nil) {
        self.v = v; self.id = id; self.heartbeatOwner = heartbeatOwner; self.sessionID = sessionID
        self.issued = issued; self.expires = expires
        self.writePreview = writePreview; self.questionPreview = questionPreview; self.planPreview = planPreview
        self.sourceProcess = sourceProcess
    }

    package var kind: BridgePermissionKind? { .init(rawValue:v) }

    fileprivate var valid: Bool {
        kind != nil && BridgeEvent.validID(sessionID) && issued < expires
            && expires.timeIntervalSince(issued) <= 120
            && (sourceProcess == nil || (kind?.isRespond == true && sourceProcess?.valid == true))
            && (kind == .respondWrite ? writePreview?.valid == true : writePreview == nil)
            && (kind == .respondQuestion ? questionPreview?.valid == true : questionPreview == nil)
            && (kind == .respondPlan ? planPreview?.valid == true : planPreview == nil)
            && (kind != .codexShellNotice || (sourceProcess?.valid == true && expires.timeIntervalSince(issued) <= 6))
    }

    fileprivate func maySendDecision(_ decision: BridgePermissionDecision) -> Bool {
        if case .release = decision { return true }
        return decision != .allowOnce || writePreview?.truncated != true
    }

    fileprivate func isCurrent(at now: Date) -> Bool { valid && issued <= now && now < expires }

    fileprivate var name: String { id.uuidString + ".json" }
}

package enum BridgePermissionDecision: Equatable, Sendable {
    case allowOnce
    case deny(String?)
    case answerQuestion([IslandQuestionSelection])
    case approvePlan(IslandPlanFixture.Mode)
    case planFeedback(String)
    case release

    fileprivate func supports(_ kind: BridgePermissionKind, preview: RespondQuestionPreview? = nil) -> Bool {
        guard kind != .codexShellNotice else { return false }
        return switch self {
        case .allowOnce, .deny: kind == .writeFixture || kind == .respondWrite
        case .answerQuestion(let selections):
            kind == .questionFixture && IslandQuestionFixture.answers(selections,for:IslandQuestionFixture.questions) != nil
                || kind == .respondQuestion && (preview?.accepts(selections) ?? RespondQuestionPreview.validSelections(selections))
        case .approvePlan(let mode): kind == .planFixture || (kind == .respondPlan && mode == .manual)
        case .planFeedback(let text):
            (kind == .planFixture && IslandPlanFixture.acceptsFeedback(text))
                || (kind == .respondPlan && RespondPlanPreview.acceptsFeedback(text))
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
    let selections: [IslandQuestionSelection]?
    let mode: IslandPlanFixture.Mode?

    func decision(for request: BridgePermissionRequest) -> BridgePermissionDecision? {
        guard v == request.v, let kind = request.kind else { return nil }
        return decision(in:kind,preview:request.questionPreview)
    }

    func decision(in kind: BridgePermissionKind, preview: RespondQuestionPreview? = nil) -> BridgePermissionDecision? {
        let answer: BridgePermissionDecision
        switch action {
        case .allowOnce:
            guard reason == nil, selections == nil, mode == nil else { return nil }
            answer = .allowOnce
        case .deny:
            guard selections == nil, mode == nil,
                  reason.map({ $0.utf8.count <= RespondWriteDenial.reasonByteLimit }) != false else { return nil }
            if kind == .respondWrite, let reason {
                guard let protected = RespondWriteDenial.protectedReason(reason) else { return nil }
                answer = .deny(protected)
            } else {
                answer = .deny(reason.map(SecretMasker.mask))
            }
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
        return answer.supports(kind,preview:preview) ? answer : nil
    }
}

package struct IslandPermissionMailbox: Sendable {
    private let endpoint = UUID()
    private let path: URL
    private let root, requests: BridgeDirectory
    private let responses: BridgeDirectory?
    private let scoped: Bool
    private let lane: BridgePermissionLane
    static let queueLockName = "permission-queue-lock"
    static let codexNoticeName = "notice.json"
    static let codexInboxName = "codex-notices"

    package init(directory: URL, lane: BridgePermissionLane = .fixture) throws {
        try self.init(directory:directory,root:BridgeDirectory.anchor(directory,privateMode:true),lane:lane)
    }

    package init(directory: URL, root: BridgeDirectory, scoped: Bool = false, lane: BridgePermissionLane = .fixture) throws {
        path = directory
        self.root = root
        self.scoped = scoped
        self.lane = lane
        requests = try root.child(lane == .codexShell ? Self.codexInboxName : "requests",privateMode:true)
        responses = lane == .codexShell ? nil : try root.child("responses",privateMode:true)
    }

    static func recognizesRetention(_ data: Data, name: String, reply: Bool) -> Bool {
        if reply {
            guard let response = try? BridgeJSON.decode(PermissionResponse.self,data),
                  let kind = BridgePermissionKind(rawValue:response.v), kind.isRespond, data.count <= kind.recordLimit
            else { return false }
            return response.requestID.uuidString + ".json" == name && response.decision(in:kind) != nil
        }
        guard let request = try? BridgeJSON.decode(BridgePermissionRequest.self,data),
              let kind = request.kind, kind.isRespond, kind != .codexShellNotice,
              data.count <= kind.recordLimit else { return false }
        return request.valid && request.name == name
    }

    static func recognizesCodexNotice(_ data: Data, name: String) -> Bool {
        guard name == codexNoticeName, data.count <= BridgePermissionKind.codexShellNotice.recordLimit,
              let notice = try? BridgeJSON.decode(BridgePermissionRequest.self,data)
        else { return false }
        return notice.kind == .codexShellNotice && notice.valid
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
        try root.checkPrivateChild(lane == .codexShell ? Self.codexInboxName : "requests",held:requests)
        if let responses { try root.checkPrivateChild("responses",held:responses) }
    }

    private func liveOwner(at now: Date) throws -> UUID? {
        try liveness(at:now)?.owner
    }

    /// The reader whose heartbeat is live at `now`, and the last instant it
    /// stays live unless the reader writes it again.
    private func liveness(at now: Date) throws -> (owner: UUID, until: Date)? {
        guard let pulse = try root.read("heartbeat",limit:64),
              (0...5).contains(now.timeIntervalSince(pulse.modified)),
              let token = String(data:pulse.data,encoding:.utf8),
              let owner = UUID(uuidString:token),
              try root.hasActiveLock(Self.leaseName(owner,lane:lane))
        else { return nil }
        return (owner,pulse.modified.addingTimeInterval(5))
    }

    /// A new reader's global lock cannot vouch for a previous heartbeat.
    static func leaseName(_ owner: UUID, lane: BridgePermissionLane = .fixture) -> String {
        let prefix: String = switch lane {
        case .fixture: "permission-reader-"
        case .respond: "respond-reader-"
        case .codexShell: "codex-shell-reader-"
        }
        return prefix + owner.uuidString + ".lock"
    }

    package func currentRespondOwner() throws -> UUID? {
        guard lane != .fixture else { return nil }
        try checkNames()
        return try liveOwner(at:.now)
    }

    package func open(sessionID: String, islandSeconds: Int, hookSeconds: Int,
                      kind: BridgePermissionKind = .writeFixture, writePreview: RespondWritePreview? = nil,
                      questionPreview: RespondQuestionPreview? = nil, planPreview: RespondPlanPreview? = nil,
                      expectedOwner: UUID? = nil, sourceProcess: BridgeProcessIdentity? = nil,
                      latestDeadline: ContinuousClock.Instant? = nil,
                      now: Date = .now, instant: ContinuousClock.Instant = .now) throws -> Pending? {
        guard lane.supports(kind), (1...120).contains(islandSeconds), hookSeconds > 5,
              !kind.isRespond || expectedOwner != nil else { return nil }
        try checkNames()
        let queueLock = try root.lock(Self.queueLockName)
        defer { withExtendedLifetime(queueLock) {} }
        try checkNames()
        guard let owner = try liveOwner(at:now), expectedOwner == nil || owner == expectedOwner else { return nil }
        let fullDeadline = instant + .seconds(min(islandSeconds,hookSeconds-5))
        let deadline = latestDeadline.map { min(fullDeadline,$0) } ?? fullDeadline
        guard deadline > instant else { return nil }
        let duration = instant.duration(to:deadline).components
        let seconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        let request = BridgePermissionRequest(v:kind.rawValue,id:UUID(),heartbeatOwner:owner,sessionID:sessionID,
                                              issued:now,expires:now.addingTimeInterval(seconds),
                                              writePreview:writePreview,questionPreview:questionPreview,planPreview:planPreview,
                                              sourceProcess:sourceProcess)
        guard request.valid else { return nil }
        let data = try BridgeJSON.encode(request)
        guard data.count <= kind.recordLimit else { throw BridgeFailure.tooLarge }
        try queueLock.check(in:root)
        if lane == .codexShell {
            // Independent, one-record mailbox. Old notices can neither
            // grow the Claude inventory nor keep a later reader from listing.
            let name = Self.codexNoticeName
            let prior = try requests.read(name,limit:kind.recordLimit,readRetention:true)
            if let prior {
                guard RespondRetention.owns(prior,name:name,area:.codexNotices,parent:try requests.identity())
                else { return nil }
                let held = ".adb-retiring-" + UUID().uuidString + "-" + name
                try requests.retire(name,as:held,previous:prior) {
                    try checkNames()
                    try queueLock.check(in:root)
                }
            }
            // Neither the ownership check nor an earlier successful move
            // authorizes overwriting a file newly placed at the public name.
            try checkNames()
            try queueLock.check(in:root)
            try requests.put(data,name:name,retention:.init(.codexNotices))
        } else {
            try requests.put(data,name:request.name,retention:kind.isRespond ? .init(.requests) : nil)
        }
        return Pending(request:request,deadline:deadline,encoded:data,endpoint:endpoint)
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
        guard instant < pending.deadline, let kind = request.kind, let responses else { return .released }
        try checkNames()
        guard try liveOwner(at:now) == request.heartbeatOwner,
              try requests.read(request.name,limit:kind.recordLimit)?.data == pending.encoded
        else { return .released }
        guard let file = try responses.read(request.name,limit:kind.recordLimit) else { return .waiting }
        let response = try BridgeJSON.decode(PermissionResponse.self,file.data)
        guard response.requestID == request.id, response.heartbeatOwner == request.heartbeatOwner,
              let decision = response.decision(for:request),
              request.maySendDecision(decision)
        else { return .released }
        try responses.remove(request.name,previous:file)
        // A replaced scope, changed owner or elapsed deadline never
        // produces an answer, even after consuming a matching file.
        try checkNames()
        guard try requests.read(request.name,limit:kind.recordLimit)?.data == pending.encoded,
              try liveOwner(at:.now) == request.heartbeatOwner, ContinuousClock.now < pending.deadline
        else { return .released }
        return decision == .release ? .released : .decided(decision)
    }

    /// Recheck the same reviewed request after building the final decision.
    package func isCurrent(_ pending: Pending) throws -> Bool {
        guard lane != .codexShell, pending.endpoint == endpoint, let kind = pending.request.kind else { return false }
        try checkNames()
        let request = pending.request
        return try liveOwner(at:.now) == request.heartbeatOwner
            && requests.read(request.name,limit:kind.recordLimit)?.data == pending.encoded
    }

    package func discard(_ pending: Pending) throws {
        guard pending.endpoint == endpoint else { throw BridgeFailure.changed }
        try pending.finished.withLock { finished in
            finished = true
            if lane == .codexShell { return }
            let request = pending.request
            try checkNames()
            if let file = try requests.read(request.name,limit:pending.encoded.count), file.data == pending.encoded {
                try requests.remove(request.name,previous:file)
            }
        }
    }

    package func list(owner: UUID, lease: BridgeDirectory.Lock, now: Date = .now) throws -> [BridgePermissionRequest] {
        try inventory(owner:owner,lease:lease,now:now).requests
    }

    /// The current requests, and when they can next change while no file does.
    package struct Inventory: Equatable, Sendable {
        package let requests: [BridgePermissionRequest]
        /// A request starts or expires, the heartbeat turns stale while a
        /// request is listed, or a stale heartbeat should be read again.
        package let recheck: Date?
    }

    package func inventory(owner: UUID, lease: BridgeDirectory.Lock, now: Date = .now) throws -> Inventory {
        try checkNames()
        try lease.check(in:root)
        // The reader rewrites its heartbeat every two seconds without touching
        // the request folder, so look again shortly instead of waiting for a file.
        guard let live = try liveness(at:now), live.owner == owner else {
            return .init(requests:[],recheck:now.addingTimeInterval(0.5))
        }
        let candidates: [BridgePermissionRequest]
        if lane == .codexShell {
            let name = Self.codexNoticeName
            guard let file = try? requests.read(name,limit:BridgePermissionKind.codexShellNotice.recordLimit,readRetention:true),
                  RespondRetention.owns(file,name:name,area:.codexNotices,parent:try requests.identity()),
                  let notice = try? BridgeJSON.decode(BridgePermissionRequest.self,file.data),
                  notice.heartbeatOwner == owner, notice.valid else { return .init(requests:[],recheck:nil) }
            candidates = [notice]
        } else {
            let listing = try requests.cursor().next(upTo:1025)
            // Never answer using a partial inventory as evidence of the head: the
            // listing must reach the end of the folder within 1,024 entries. The
            // bridge's own temporary and retiring files are not requests and do not
            // count toward the 128 the reader considers; any other name does.
            let counted = listing.names.filter { !$0.hasPrefix(".adb-") }
            guard listing.finished, counted.count <= 128 else { throw BridgeFailure.tooLarge }
            candidates = counted.sorted().compactMap { name in
                guard name.hasSuffix(".json"), UUID(uuidString:String(name.dropLast(5))) != nil,
                      let file = try? requests.read(name,limit:BridgePermissionKind.maximumRecordBytes),
                      let request = try? BridgeJSON.decode(BridgePermissionRequest.self,file.data),
                      request.name == name, request.heartbeatOwner == owner, request.valid,
                      let kind = request.kind, lane.supports(kind), file.data.count <= kind.recordLimit
                else { return nil }
                return request
            }
        }
        let current = candidates.filter { $0.isCurrent(at:now) }
        // A listed request also leaves when the heartbeat turns stale, which
        // changes no request file either. An empty list has nothing to drop.
        let heartbeat = current.isEmpty ? nil : live.until
        return .init(requests:current,
                     recheck:[Self.nextBoundary(of:candidates,after:now),heartbeat].compactMap { $0 }.min())
    }

    /// The first start or expiry after `now`; the listed set changes only there.
    static func nextBoundary(of requests: [BridgePermissionRequest], after now: Date) -> Date? {
        requests.flatMap { [$0.issued, $0.expires] }.filter { $0 > now }.min()
    }

    /// Yield once the folder is watched, then whenever its entries change.
    /// Requests are published by rename and removed by unlink, so a listed
    /// name has complete content. Finish when the folder itself is replaced.
    package func changes() -> AsyncStream<Void> {
        let directory = requests
        return AsyncStream(bufferingPolicy:.bufferingNewest(1)) { continuation in
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor:directory.fd,
                eventMask:[.write,.delete,.rename,.revoke],queue:DispatchQueue(label:"AgentDashboard.island.permissions"))
            source.setEventHandler {
                let invalid: DispatchSource.FileSystemEvent = [.delete,.rename,.revoke]
                if source.data.intersection(invalid).isEmpty { continuation.yield(()) }
                else { continuation.finish() }
            }
            source.setCancelHandler { _ = directory.fd }
            source.resume()
            continuation.onTermination = { _ in source.cancel() }
            continuation.yield(())
        }
    }

    package func answer(_ request: BridgePermissionRequest, decision: BridgePermissionDecision,
                        owner: UUID, lease: BridgeDirectory.Lock, oldestOnly: Bool = false,
                        now: Date = .now) throws {
        guard let responses else { throw BridgeFailure.badConfiguration }
        try checkNames()
        // Share the publication lock when acting on a displayed head. A
        // delayed refresh must not approve while an earlier request is already queued.
        let queueLock = oldestOnly ? try root.lock(Self.queueLockName) : nil
        defer { withExtendedLifetime(queueLock) {} }
        try checkNames()
        try lease.check(in:root)
        guard let kind = request.kind, lane.supports(kind), request.heartbeatOwner == owner,
              request.isCurrent(at:now), try liveOwner(at:now) == owner,
              let pending = try requests.read(request.name,limit:kind.recordLimit),
              try BridgeJSON.decode(BridgePermissionRequest.self,pending.data) == request
        else { throw BridgeFailure.changed }
        guard decision.supports(kind,preview:request.questionPreview),
              request.maySendDecision(decision) else { throw BridgeFailure.badConfiguration }
        if oldestOnly {
            let head = try list(owner:owner,lease:lease,now:now).min {
                if $0.issued != $1.issued { return $0.issued < $1.issued }
                return $0.id.uuidString < $1.id.uuidString
            }
            guard head == request else { throw BridgeFailure.changed }
        }
        let action: PermissionResponse.Action
        var reason: String?, selections: [IslandQuestionSelection]?, mode: IslandPlanFixture.Mode?
        switch decision {
        case .allowOnce: action = .allowOnce
        case .release: action = .release
        case .answerQuestion(let answer): action = .answerQuestion; selections = answer
        case .approvePlan(let selection): action = .approvePlan; mode = selection
        case .planFeedback(let text): action = .planFeedback; reason = text
        case .deny(let input):
            action = .deny
            if kind == .respondWrite, let input {
                guard let protected = RespondWriteDenial.protectedReason(input) else { throw BridgeFailure.badConfiguration }
                reason = protected
            } else {
                guard input.map({ $0.utf8.count <= RespondWriteDenial.reasonByteLimit }) != false else { throw BridgeFailure.tooLarge }
                reason = input.map(SecretMasker.mask)
                guard reason.map({ $0.utf8.count <= RespondWriteDenial.reasonByteLimit }) != false else { throw BridgeFailure.tooLarge }
            }
        }
        let data = try BridgeJSON.encode(PermissionResponse(v:request.v,requestID:request.id,heartbeatOwner:owner,
                                                            action:action,reason:reason,selections:selections,mode:mode))
        guard data.count <= kind.recordLimit else { throw BridgeFailure.tooLarge }
        try queueLock?.check(in:root)
        try responses.put(data,name:request.name,retention:kind.isRespond ? .init(.responses) : nil)
    }
}
