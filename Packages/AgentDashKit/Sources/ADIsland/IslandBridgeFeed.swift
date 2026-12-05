import ADBridgeKit
import ADCore
import Foundation

public struct IslandBridgeUpdate: Sendable {
    public let connections: IslandConnections
    public let status: BridgeInstallStatus
    public let lastEvent: Date?
    public let rejected, unknownVersion: Int
}

/// No model or window owns this loop. Subscribe before the snapshot so writes
/// during launch cannot be missed. Closing the scope cancels its two children.
public enum IslandBridgeFeed {
    public static func run(_ spool: IslandSpool, report: @escaping @Sendable (IslandBridgeUpdate) async -> Void) async throws {
        try Task.checkCancellation()
        let reader = try spool.acquireReader()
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
                    await report(.init(connections:state, status:current, lastEvent:latest.values.max(),
                                       rejected:rejected, unknownVersion:unknown))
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
                  iTermSessionGUID:$0.iTermSessionGUID)
        }, recordID:event.id)
    }
}
