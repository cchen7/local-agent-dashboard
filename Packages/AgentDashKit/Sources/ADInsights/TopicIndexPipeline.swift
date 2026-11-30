import ADStore

/// Runs on an actor separate from the UI and the ingestion writer. No work
/// is scheduled while the owned index has no changed documents.
public actor TopicIndexPipeline {
    private let store: AgentStore
    private let scoring: IndexTopicScoring
    private let delay: Duration

    /// SPEC §7 step 5: keywords refresh 30 s after new events (DEV-111).
    public init(store: AgentStore, delay: Duration = .seconds(30)) throws {
        self.store = store
        self.delay = delay
        scoring = try LocalIndexMaintenance.topicScoring()
    }

    /// After queued work appears, wait once and then refresh everything queued
    /// by then, including work that lands during that refresh. A busy session
    /// refreshes about once per delay instead of after every committed batch.
    public func run() async throws {
        for try await revision in store.topicWorkUpdates() {
            try Task.checkCancellation()
            guard revision != nil else { continue }
            if delay > .zero { try await Task.sleep(for: delay) }
            try refresh()
        }
    }

    @discardableResult
    public func refresh() throws -> Int {
        var after: Int64 = 0
        var applied = 0
        while true {
            try Task.checkCancellation()
            let batch = try store.prepareTopicUpdates(scoring: scoring, afterID: after)
            if let last = batch.last {
                applied += try store.applyTopicUpdates(batch)
                after = last.sessionID
            } else if after > 0 {
                // Visit any earlier sessions that changed during this pass,
                // without letting a busy session starve later documents.
                after = 0
            } else { return applied }
        }
    }
}
