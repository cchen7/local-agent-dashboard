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
        let owner = UUID()
        try Task.checkCancellation()
        try spool.pulse(owner:owner)
        defer { spool.releaseHeartbeat(owner:owner) }
        let signals = try spool.changes()
        let refresh = AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        var initial = IslandConnections(), last: Date?
        let snapshot = try spool.sessionSnapshot()
        initial.apply(snapshot.map(connection), now:.now)
        last = snapshot.map(\.timestamp).max()
        _ = try spool.prune()
        let seed = initial, lastAtStart = last
        try await withThrowingTaskGroup(of:Void.self) { group in
            group.addTask {
                defer { refresh.continuation.finish() }
                for await _ in signals { try Task.checkCancellation(); refresh.continuation.yield(()) }
                throw BridgeFailure.changed
            }
            group.addTask {
                var state = seed, latest = lastAtStart, rejected = 0, unknown = 0
                var expiration: Task<Void,Never>?
                defer { expiration?.cancel() }
                for await _ in refresh.stream {
                    try Task.checkCancellation()
                    guard let status = try spool.installerStatus() else { throw BridgeFailure.unowned }
                    var more: Bool
                    repeat {
                        try Task.checkCancellation()
                        let now = Date(), batch = try spool.consumeEvents(now:now)
                        state.apply(batch.events.map(connection),now:now)
                        if let at = batch.events.map(\.timestamp).max() { latest = max(at,latest ?? at) }
                        rejected += batch.rejected; unknown += batch.unknownVersion; more = batch.hasMore
                        if more { await Task.yield() }
                    } while more
                    state.keepAgents(Set(status.agents.compactMap { row in
                        guard row.state == .installed else { return nil }
                        return row.agent == .claude ? AgentKind.claudeCode : AgentKind.copilot
                    }))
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
                    await report(.init(connections:state, status:status, lastEvent:latest,
                                       rejected:rejected, unknownVersion:unknown))
                }
                throw BridgeFailure.changed
            }
            group.addTask {
                var nextPrune = ContinuousClock.now.advanced(by:.seconds(3600))
                while !Task.isCancelled {
                    try await Task.sleep(for:.seconds(2)); try Task.checkCancellation()
                    try spool.pulse(owner:owner)
                    if ContinuousClock.now >= nextPrune {
                        _ = try spool.prune(); nextPrune = .now.advanced(by:.seconds(3600))
                        refresh.continuation.yield(())
                    }
                }
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }

    private static func connection(_ event: BridgeEvent) -> IslandConnectionEvent {
        let key = SessionKey(agent:event.agent == .claude ? .claudeCode : .copilot, nativeID:event.sessionID)
        let kind: IslandConnectionEvent.Kind = switch event.event {
        case .sessionStart: .start; case .promptSubmit: .prompt; case .sessionEnd: .end
        }
        return .init(key, at:event.timestamp, kind:kind, terminal:event.terminal.map {
            .init(bundleID:$0.bundleID, directory:$0.cwd, tty:$0.tty)
        }, recordID:event.id)
    }
}
