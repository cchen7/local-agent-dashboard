import ADBridgeKit
import ADCore
import Foundation

public struct IslandBridgeUpdate: Sendable {
    public let connections: IslandConnections
    public let status: BridgeInstallStatus
    public let lastEvent: Date?
    public let rejected, unknownVersion: Int
    public let qualificationApprovals: [IslandPermissionQualification.Request]
}

/// Narrow API for permission presentation and scoped decisions. No caller
/// receives the Reader or can hold its lease beyond the scoped worker.
public enum IslandPermissionQualification {
    public struct Request: Equatable, Sendable {
        fileprivate let source: BridgePermissionRequest
        public var id: UUID { source.id }
        public var session: SessionKey { .init(agent:isCodexShellNotice ? .codex : .claudeCode,nativeID:source.sessionID) }
        public var sourceProcess: IslandProcessIdentity? {
            source.sourceProcess.map { .init(pid:$0.pid,startedAtMicros:$0.startedAtMicros) }
        }
        public var issued: Date { source.issued }
        public var expires: Date { source.expires }
        public var isQuestionFixture: Bool { source.kind == .questionFixture }
        public var isRespondQuestion: Bool { source.kind == .respondQuestion }
        public var isQuestion: Bool { isQuestionFixture || isRespondQuestion }
        public var questionDraft: IslandQuestionDraft? {
            if isQuestionFixture { return IslandPermissionQualification.questionDraft }
            guard let preview = source.questionPreview else { return nil }
            let questions = preview.questions.compactMap { item -> IslandQuestionDraft.Question? in
                let options = item.options.map { IslandQuestionDraft.Option(protectedTitle:$0.label,protectedDetail:$0.description) }
                return .init(prompt:item.prompt,options:options,multiple:item.multiple)
            }
            guard questions.count == preview.questions.count else { return nil }
            return IslandQuestionDraft(questions)
        }

        public func acceptsOther(_ text: String, at step: Int) -> Bool {
            source.questionPreview?.acceptsOther(text,at:step) ?? IslandQuestionDraft.acceptsOther(text)
        }
        public var isPlanFixture: Bool { source.kind == .planFixture }
        public var isRespondPlan: Bool { source.kind == .respondPlan }
        public var isPlan: Bool { isPlanFixture || isRespondPlan }
        public var plan: IslandPlan? {
            if isPlanFixture { return IslandPermissionQualification.plan }
            return source.planPreview.map { IslandPlan($0.markdown) }
        }

        public var protectedPlanSource: String? { source.planPreview?.markdown }

        public func acceptsFeedback(_ text: String) -> Bool {
            if isPlanFixture { return IslandPlanFixture.acceptsFeedback(text) }
            return isRespondPlan && RespondPlanPreview.acceptsFeedback(text)
        }

        public var isWriteFixture: Bool { source.kind == .writeFixture }
        public var isRespondWrite: Bool { source.kind == .respondWrite }
        public var isCodexShellNotice: Bool { source.kind == .codexShellNotice }
        public var canAllowOnce: Bool { source.writePreview?.truncated != true && !isCodexShellNotice }
        public var localReminder: IslandApprovalReminder.Pending? {
            guard isRespondWrite || isRespondQuestion || isRespondPlan else { return nil }
            return .init(id:id,expires:expires)
        }

        public func acceptsWriteDenialReason(_ text: String) -> Bool {
            isRespondWrite && RespondWriteDenial.protectedReason(text) != nil
        }
    }

    public static func queue(for requests: [Request]) -> IslandApprovalQueue? {
        let summaries = requests.compactMap { request -> IslandApprovalQueue.Request? in
            let tool: String
            let details: IslandApprovalDetails
            var project: String? = "Disposable test workspace"
            switch request.source.kind {
            case .writeFixture:
                tool = "Write"
                details = .command("Write synthetic-exp-marker.txt",directory:"Disposable test workspace")
            case .questionFixture: tool = "AskUserQuestion"; details = .unavailable
            case .respondQuestion: tool = "AskUserQuestion"; project = nil; details = .unavailable
            case .planFixture: tool = "ExitPlanMode"; details = .unavailable
            case .respondPlan: tool = "ExitPlanMode"; project = nil; details = .unavailable
            case .respondWrite:
                guard let preview = request.source.writePreview else { return nil }
                tool = "Write"; project = preview.project
                details = .write(target:preview.target,contents:preview.contents,truncated:preview.truncated)
            case .codexShellNotice:
                tool = "Bash"; project = nil
                details = .unavailable
            case nil: return nil
            }
            return .init(id:request.id,agent:request.session.agent,project:project,
                         tool:tool,received:request.issued,details:details)
        }
        guard summaries.count == requests.count else { return nil }
        return IslandApprovalQueue(summaries)
    }

    public static let plan = IslandPlan(IslandPlanFixture.markdown)
    public enum PlanApprovalMode: Sendable { case auto, manual }

    public static let questionDraft: IslandQuestionDraft? = {
        let source = IslandQuestionFixture.questions
        let questions = source.compactMap { item -> IslandQuestionDraft.Question? in
            let options = item.options.compactMap { IslandQuestionDraft.Option(title:$0.label,detail:$0.description) }
            guard options.count == item.options.count else { return nil }
            return .init(prompt:item.question,options:options,multiple:item.multiSelect)
        }
        guard questions.count == source.count else { return nil }
        return IslandQuestionDraft(questions)
    }()

    private static func selections(_ draft: IslandQuestionDraft, for request: Request) -> [IslandQuestionSelection]? {
        guard draft.ready, draft.questions == request.questionDraft?.questions else { return nil }
        if let preview = request.source.questionPreview {
            let selections = draft.answers.map { IslandQuestionSelection(optionIndexes:$0.order,other:$0.other) }
            return preview.accepts(selections) ? selections : nil
        }
        let selections = draft.answers.map {
            IslandQuestionSelection(optionIndexes:$0.options.sorted(),other:$0.other)
        }
        return IslandQuestionFixture.answers(selections,for:IslandQuestionFixture.questions) != nil ? selections : nil
    }

    public static func canSend(_ draft: IslandQuestionDraft, for request: Request) -> Bool {
        selections(draft,for:request) != nil
    }

    public enum Choice: Sendable {
        case allowOnce, deny, release
        case denyWithReason(String)
        case answerQuestion(IslandQuestionDraft)
        case approvePlan(PlanApprovalMode), planFeedback(String)

        fileprivate func decision(for request: Request) -> BridgePermissionDecision? {
            guard !request.isCodexShellNotice else { return nil }
            return switch self {
            case .allowOnce: .allowOnce
            case .deny: .deny(nil)
            case .denyWithReason(let text):
                request.isRespondWrite ? RespondWriteDenial.protectedReason(text).map { .deny($0) } : nil
            case .release: .release
            case .answerQuestion(let draft): IslandPermissionQualification.selections(draft,for:request).map(BridgePermissionDecision.answerQuestion)
            case .approvePlan(let mode): .approvePlan(mode == .auto ? .auto : .manual)
            case .planFeedback(let text): .planFeedback(text)
            }
        }
    }
    public struct Intent: Sendable {
        fileprivate let request: Request
        fileprivate let choice: Choice
        public init(request: Request, choice: Choice) { self.request = request; self.choice = choice }
    }
}

/// No model or window owns this loop. Subscribe before the snapshot so writes
/// during launch cannot be missed. Closing the scope cancels its two children.
public enum IslandBridgeFeed {
    public static func run(_ spool: IslandSpool, report: @escaping @Sendable (IslandBridgeUpdate) async -> Void) async throws {
        try await run(spool,qualification:nil,report:report)
    }

    public static func runPermissionQualification(_ spool: IslandSpool, intents: AsyncStream<IslandPermissionQualification.Intent>,
                                                   completed: @escaping @Sendable (UUID, Bool) async -> Void,
                                                   report: @escaping @Sendable (IslandBridgeUpdate) async -> Void) async throws {
        try await run(spool,qualification:.init(lane:.fixture,intents:intents,completed:completed),report:report)
    }

    public static func runRespond(_ spool: IslandSpool, intents: AsyncStream<IslandPermissionQualification.Intent>,
                                  completed: @escaping @Sendable (UUID, Bool) async -> Void,
                                  report: @escaping @Sendable (IslandBridgeUpdate) async -> Void) async throws {
        try await run(spool,qualification:.init(lane:.respond,intents:intents,completed:completed),report:report)
    }

    public static func runCodexShell(_ spool: IslandSpool, intents: AsyncStream<IslandPermissionQualification.Intent>,
                                     completed: @escaping @Sendable (UUID, Bool) async -> Void,
                                     report: @escaping @Sendable (IslandBridgeUpdate) async -> Void) async throws {
        try await run(spool,qualification:.init(lane:.codexShell,intents:intents,completed:completed),report:report)
    }

    private struct Qualification: Sendable {
        let lane: BridgePermissionLane
        let intents: AsyncStream<IslandPermissionQualification.Intent>
        let completed: @Sendable (UUID, Bool) async -> Void
    }

    private static func run(_ spool: IslandSpool, qualification: Qualification?,
                            report: @escaping @Sendable (IslandBridgeUpdate) async -> Void) async throws {
        try Task.checkCancellation()
        let reader: IslandSpool.Reader
        switch qualification?.lane {
        case .fixture: reader = try spool.acquirePermissionReader()
        case .respond: reader = try spool.acquireRespondReader()
        case .codexShell: reader = try spool.acquireCodexShellReader()
        case nil: reader = try spool.acquireReader()
        }
        let signals = try spool.changes()
        let refresh = AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        try reader.prune()
        try await withThrowingTaskGroup(of:Void.self) { group in
            group.addTask {
                defer { refresh.continuation.finish() }
                for await _ in signals { try Task.checkCancellation(); refresh.continuation.yield(()) }
                throw BridgeFailure.changed
            }
            group.addTask {
                var state = IslandConnections(), rejected = 0, unknown = 0
                var registered: [BridgeAgent:UUID] = [:], latest: [BridgeAgent:Date] = [:]
                func apply(_ events: [BridgeEvent], now: Date) {
                    let active = events.filter { registered[$0.agent] == $0.installationID }
                    for event in active { latest[event.agent] = max(event.timestamp,latest[event.agent] ?? event.timestamp) }
                    state.apply(active.map(connection),now:now)
                }
                var expiration: Task<Void,Never>?
                defer { expiration?.cancel() }
                for await _ in refresh.stream {
                    try Task.checkCancellation()
                    guard let status = try spool.installerStatus() else { throw BridgeFailure.unowned }
                    let installations = status.installations
                    if registered != installations {
                        let retained = installations.keys.filter { installations[$0] == registered[$0] }
                        state.keepAgents(Set(retained.map(agentKind)))
                        latest = latest.filter { retained.contains($0.key) }
                        let changed = installations.filter { registered[$0.key] != $0.value }
                        registered = installations
                        let now = Date()
                        apply(try reader.snapshot(for:changed,now:now),now:now)
                    }
                    var more: Bool
                    repeat {
                        try Task.checkCancellation()
                        let now = Date(), batch = try reader.consumeEvents(now:now)
                        apply(batch.events,now:now)
                        rejected += batch.rejected; unknown += batch.unknownVersion; more = batch.hasMore
                        if more { await Task.yield() }
                    } while more
                    // A publication can race a registration change. Don't
                    // report the obsolete one; the next snapshot can recover
                    // current events consumed while the status was changing.
                    guard let current = try spool.installerStatus() else { throw BridgeFailure.unowned }
                    if current.installations != registered {
                        refresh.continuation.yield(())
                        continue
                    }
                    expiration?.cancel()
                    expiration = state.nextExpiry.map { deadline in
                        Task {
                            // The retention window includes the deadline itself.
                            let delay = max(0,deadline.timeIntervalSinceNow) + 0.001
                            do {
                                try await Task.sleep(for:.seconds(delay))
                                refresh.continuation.yield(())
                            } catch {}
                        }
                    }
                    let approvals = try qualification == nil ? [] : reader.pendingPermissions().map {
                        IslandPermissionQualification.Request(source:$0)
                    }
                    await report(.init(connections:state, status:current, lastEvent:latest.values.max(),
                                       rejected:rejected, unknownVersion:unknown, qualificationApprovals:approvals))
                }
                throw BridgeFailure.changed
            }
            group.addTask {
                var nextPrune = ContinuousClock.now.advanced(by:.seconds(3600))
                while !Task.isCancelled {
                    try await Task.sleep(for:.seconds(2)); try Task.checkCancellation()
                    try reader.pulse()
                    if ContinuousClock.now >= nextPrune {
                        try reader.prune(); nextPrune = .now.advanced(by:.seconds(3600))
                        refresh.continuation.yield(())
                    }
                }
            }
            if let qualification {
                group.addTask {
                    for await intent in qualification.intents {
                        try Task.checkCancellation()
                        let written: Bool
                        do {
                            guard let decision = intent.choice.decision(for:intent.request) else { throw BridgeFailure.badConfiguration }
                            try reader.answerOldestPermission(intent.request.source,decision:decision)
                            written = true
                        } catch { written = false }
                        await qualification.completed(intent.request.id,written)
                        refresh.continuation.yield(())
                    }
                }
                group.addTask {
                    // Sample only while a permission reader is selected. The
                    // default Connected feed does not watch request files.
                    var previous: [BridgePermissionRequest]?
                    while !Task.isCancelled {
                        let current = try reader.pendingPermissions()
                        if previous != current { previous = current; refresh.continuation.yield(()) }
                        try await Task.sleep(for:.milliseconds(40))
                    }
                }
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }

    private static func agentKind(_ agent: BridgeAgent) -> AgentKind { agent == .claude ? .claudeCode : .copilot }

    private static func connection(_ event: BridgeEvent) -> IslandConnectionEvent {
        let key = SessionKey(agent:agentKind(event.agent), nativeID:event.sessionID)
        let kind: IslandConnectionEvent.Kind = switch event.event {
        case .sessionStart: .start; case .promptSubmit: .prompt; case .sessionEnd: .end
        }
        return .init(key, at:event.timestamp, kind:kind, terminal:event.terminal.map {
            .init(bundleID:$0.bundleID,directory:$0.cwd,tty:$0.tty,
                  process:$0.process.map { .init(pid:$0.pid,startedAtMicros:$0.startedAtMicros) },
                  iTermSessionGUID:$0.iTermSessionGUID,ptyGeneration:$0.ptyGeneration.map {
                      .init(fileSystemDevice:$0.fileSystemDevice,terminalDevice:$0.terminalDevice,inode:$0.inode)
                  })
        }, recordID:event.id,sourceProcess:event.sourceProcess.map {
            .init(pid:$0.pid,startedAtMicros:$0.startedAtMicros)
        })
    }
}
