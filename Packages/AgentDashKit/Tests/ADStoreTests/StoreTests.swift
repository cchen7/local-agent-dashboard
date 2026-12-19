import Foundation
import Testing
import GRDB
import ADCore
@testable import ADStore

/// Synthetic data only. Each test owns and removes only its UUID-named temp directory.
private func withStore(_ body: (AgentStore, URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agentdash-m0-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(AgentStore(databaseURL: directory.appendingPathComponent("index.sqlite")), directory)
}

private func seed(_ store: AgentStore) throws -> SessionRecord {
    let sourceID = try store.upsertSource(Source(agent: .codex, label: "Synthetic",
                                                rootURL: URL(fileURLWithPath: "/synthetic/source")))
    let session = SessionRecord(key: .init(agent: .codex, nativeID: "synthetic-session"),
                                sourceID: sourceID, environment: "Test", title: "Synthetic session")
    try store.write([.session(session)])
    return session
}

@Test("M0 / ADP-2: fresh and reopened WAL database has its tables, foreign keys and tokenizer")
func freshAndReopened() throws {
    try withStore { store, directory in
        let session = try seed(store)
        try store.write([.event(.init(session: session.key, sequence: 0, timestamp: 123,
                                     kind: .user, text: "修复登录问题", dedupeKey: "synthetic:e0"))])
        let reopened = try AgentStore(databaseURL: directory.appendingPathComponent("index.sqlite"))
        #expect(try reopened.events(in: session.key).count == 1)
        try reopened.databasePool.read { db throws -> Void in
            #expect(try String.fetchOne(db, sql: "PRAGMA journal_mode") == "wal")
            #expect(try Int.fetchOne(db, sql: "PRAGMA foreign_keys") == 1)
            #expect(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") ==
                ["archive_retention", "context_measurement_model", "copilot_accounting", "exclusion_source_identity", "inherited_transcript", "live_topic_index", "original_tool_input", "project_pin_preferences", "project_usage_scope_edges", "running_session_activity", "saved_search_sidebar_filter", "session_exclusions", "session_record_identity", "session_titles", "session_usage_rollup", "source_removal", "source_root_identity", "status_inference", "structured_tool_actions", "tool_output_archive", "transcript_tool_pairs", "v1", "v2_jsonl_checkpoint", "v3_session_parent_hint", "v4_codex_index", "v9_token_minutes",
                 "v10_usage_readouts", "v11_token_quotes", "v12_cache_savings", "v13_usage_chart_changes",
                 "usage_cost_peak_index", "reapply_mapped_workspace_exclusions", "session_parent_indexes",
                 "source_resume_indexing"].sorted())
            for name in ["sources", "source_root_identities", "source_files", "projects", "sessions", "events", "events_fts", "blobs",
                         "file_touches", "commands", "token_events", "token_minute", "rate_limit_snapshots",
                         "session_keywords", "term_df", "saved_searches", "app_meta", "copilot_usage_snapshots", "session_usage_rollup"] {
                #expect(try db.tableExists(name))
            }
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM events_fts WHERE events_fts MATCH ?", arguments: ["登录"]) == 1)
            #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
        }
        // FR-STO-1: clear, expiry and exclusion must not scan `sessions` for its self references.
        try reopened.databasePool.write { db in
            try db.execute(sql: "CREATE TEMP TABLE picked(id INTEGER PRIMARY KEY)")
            defer { try? db.execute(sql: "DROP TABLE temp.picked") }
            for (column, index) in [("parent_session_id", "sessions_parent"), ("resumed_from_session_id", "sessions_resumed_from")] {
                for filter in ["=?", " IN (SELECT id FROM temp.picked)"] {
                    let sql = "EXPLAIN QUERY PLAN UPDATE sessions SET \(column)=NULL WHERE \(column)\(filter)"
                    let plan = try String.fetchAll(db, sql: sql, arguments: filter == "=?" ? [1] : [],
                                                   adapter: SuffixRowAdapter(fromIndex: 3))
                    #expect(plan.contains { $0.hasPrefix("SEARCH sessions USING") && $0.contains(" INDEX \(index) (") }, "\(plan)")
                }
            }
        }
    }
}

@Test("SEC-7: upgrading reapplies saved mapped exclusions before exposing search and usage")
func upgradesMissedMappedExclusions() throws {
    try withStore { store, dir in
        let sourceID = try store.upsertSource(.init(agent: .codex, label: "Synthetic", rootURL: dir,
            pathMappings: [.init(from: "/recorded", to: "/host")]))
        let time: Int64 = 1_792_000_000_000
        let denied = SessionKey(agent: .codex, nativeID: "synthetic-legacy-hidden")
        let allowed = SessionKey(agent: .codex, nativeID: "synthetic-legacy-public")
        let historical = SessionKey(agent: .codex, nativeID: "synthetic-legacy-retained")
        let file = try store.upsertFile(.init(sourceID: sourceID, relativePath: "generated.jsonl", role: .session),
                                        checkpoint: nil)
        let cursor = Checkpoint(inode: 1, size: 20, offset: 20, parserVersion: 6, sequence: 4, previousTimestamp: time)
        try store.write([
            .session(.init(key: denied, sourceID: sourceID, fileID: file, environment: "Synthetic", cwd: "/recorded//./private/live")),
            .event(.init(session: denied, sequence: 0, timestamp: time, kind: .user, text: "synthetic legacy marker", dedupeKey: "legacy:hidden")),
            .tokens(.init(session: denied, timestamp: time, counts: .init(output: 17), dedupeKey: "legacy:hidden:tokens")),
            .session(.init(key: allowed, sourceID: sourceID, environment: "Synthetic", cwd: "/recorded//./public")),
            .event(.init(session: allowed, sequence: 0, timestamp: time, kind: .user, text: "synthetic legacy marker", dedupeKey: "legacy:allowed")),
            .tokens(.init(session: allowed, timestamp: time, counts: .init(output: 3), dedupeKey: "legacy:allowed:tokens")),
            .session(.init(key: historical, sourceID: sourceID, environment: "Synthetic", cwd: "/recorded//./private/retained")),
            .tokens(.init(session: historical, timestamp: time, counts: .init(output: 5), dedupeKey: "legacy:retained:tokens")),
        ], fileID: file, checkpoint: cursor)
        try store.databasePool.write { db in
            try db.execute(sql: "UPDATE sessions SET source_deleted_at=? WHERE native_id=?",
                           arguments: [Int64(1), historical.nativeID])
        }
        #expect(try store.setArchiveRetention(.quarterYear, now: time, hostHome: nil) == 1)

        // Model the immediately preceding schema, with a saved policy whose
        // mapped matches were missed by the old implementation.
        let policy = SessionExclusionPolicy(patterns: ["/host/private/**"], hostHome: nil, revision: 1)
        let bytes = try JSONEncoder().encode(policy)
        try store.databasePool.write { db in
            try db.execute(sql: "INSERT INTO app_meta(key,value) VALUES('session_exclusion_policy',?)",
                           arguments: [String(decoding: bytes, as: UTF8.self)])
            try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier='reapply_mapped_workspace_exclusions'")
        }
        let scope = IndexedSearchScope(now: time + 1_000, timeZone: .gmt)
        let query = try SearchQuery.parse("legacy")
        let window = try UsageWindow.make(.hour, now: time + 1_000, timeZone: .gmt)
        #expect(try store.searchIndex(query, scope: scope).sessionCount == 2)
        #expect(try store.usage(window: window).totals.counts.total == 25)
        try store.databasePool.close()

        let migrated = try AgentStore(databaseURL: dir.appendingPathComponent("index.sqlite"))
        #expect(try migrated.sessionExclusionPatterns() == ["/host/private/**"])
        #expect(try migrated.events(in: denied).isEmpty)
        #expect(try migrated.events(in: allowed).count == 1)
        #expect(try migrated.searchIndex(query, scope: scope).groups.map(\.session) == [allowed])
        #expect(try migrated.usage(window: window).totals.counts.total == 3)
        #expect(try migrated.checkpoint(for: file)?.parserVersion == 0)
        #expect(try migrated.databasePool.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM retained_archive_scopes")
        } == 0)
        #expect(try migrated.databasePool.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM session_exclusion_keys WHERE source_id=?", arguments: [sourceID])
        } == 2)
    }
}

@Test("ADP-2 / FR-TK: upgrading a v1 database retains its source progress and projects existing tokens")
func upgradesLegacyCheckpoint() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("jsonl-migration-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("index.sqlite")
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let original = try String(contentsOf: package.appendingPathComponent("Sources/ADStore/Resources/v1.sql"),
                              encoding: .utf8)
    do {
        var config = Configuration()
        config.prepareDatabase { $0.add(tokenizer: AgentDashTokenizer.self) }
        let legacy = try DatabaseQueue(path: url.path, configuration: config)
        var migrations = DatabaseMigrator()
        migrations.registerMigration("v1") { db in try db.execute(sql: original) }
        try migrations.migrate(legacy)
        try legacy.write { db in
            try db.execute(sql: """
                INSERT INTO sources(id,agent,label,root_path,access_kind)
                VALUES(1,'codex','Synthetic','/synthetic','default_location');
                INSERT INTO source_files(id,source_id,rel_path,role,inode,size,mtime_ns,read_offset,
                                         last_seq,previous_ts,parser_version,state,unknown_records)
                VALUES(1,1,'file.jsonl','session',17,12,100,10,3,200,2,'partial',1);
                INSERT INTO sessions(id,agent,native_id,source_id,environment,status)
                VALUES(1,'codex','synthetic-legacy',1,'Test','completed');
                INSERT INTO token_events(session_id,agent,model,ts,input_fresh,cache_read,output,reasoning,
                    cost_micro_usd,price_status,price_ref,dedupe_key)
                VALUES(1,'codex','synthetic',60001,5,4,3,2,17,'priced','synthetic-legacy','legacy-usage');
                """)
        }
    }

    let upgraded = try AgentStore(databaseURL: url)
    #expect(try upgraded.checkpoint(for: 1) == Checkpoint(inode: 17, size: 12, offset: 10, parserVersion: 2,
                                                         sequence: 3, previousTimestamp: 200,
                                                         modificationTimeNS: 100, unknownRecords: 1))
    let window = try UsageWindow.make(.hour, now: 90_000, timeZone: .gmt)
    let report = try upgraded.usage(window: window)
    #expect(report.totals.counts.total == 12)
    #expect(report.totals.costMicroUSD == 17 && report.totals.unpricedTokens == 0)
    try upgraded.databasePool.read { db throws -> Void in
        let row = try #require(try Row.fetchOne(db, sql: "SELECT * FROM session_usage_rollup WHERE session_id=1"))
        let facts = IndexedSessionUsageSummary(row)
        #expect(facts.totals == report.totals && !facts.hasApproximateQuote)
    }
}

@Test("ADP-2/3: a stale batch cannot write records or overwrite the winning checkpoint")
func staleFileBatchIsAtomic() throws {
    try withStore { store, _ in
        let session = try seed(store)
        let file = SourceFile(sourceID: session.sourceID, relativePath: "synthetic.jsonl", role: .session)
        let fileID = try store.upsertFile(file, checkpoint: nil)
        let first = Checkpoint(inode: 3, size: 12, offset: 12, parserVersion: 1, sequence: 0,
                               previousTimestamp: 4, device: 2, modificationTimeNS: 5)
        try store.commitFileBatch([], for: fileID, from: nil, to: first)
        let staleEvent = EventRecord(session: session.key, sequence: 0, timestamp: 4, kind: .assistant,
                                     text: "Stale synthetic text", dedupeKey: "synthetic:stale")
        #expect(throws: StoreError.staleCheckpoint) {
            try store.commitFileBatch([.event(staleEvent)], for: fileID, from: nil, to: first)
        }
        #expect(try store.events(in: session.key).isEmpty)
        #expect(try store.checkpoint(for: fileID) == first)
    }
}

@Test("NFR-3: reused event and token statements rebind after transaction rollback")
func cachedWritesKeepSessionBindingsAfterRollback() throws {
    try withStore { store, _ in
        let first = try seed(store)
        let secondKey = SessionKey(agent: .codex, nativeID: "synthetic-second")
        try store.write([.session(.init(key: secondKey, sourceID: first.sourceID, environment: "Test"))])

        let firstEvent = EventRecord(session: first.key, sequence: 0, timestamp: 100, kind: .assistant,
                                     text: "first synthetic message", dedupeKey: "synthetic:first:event")
        let firstUsage = TokenEvent(session: first.key, timestamp: 100, model: "synthetic",
                                    counts: .init(inputFresh: 7, cacheRead: 2, cacheWrite: 1, output: 9, reasoning: 1),
                                    dedupeKey: "synthetic:first:tokens")
        try store.write([.event(firstEvent), .tokens(firstUsage)])

        let discarded = EventRecord(session: secondKey, sequence: 1, timestamp: 200, kind: .assistant,
                                     text: "discarded synthetic message", dedupeKey: "synthetic:second:attempt")
        let invalid = TokenEvent(session: secondKey, timestamp: 200, model: "synthetic", counts: .init(inputFresh: -1),
                                 dedupeKey: "synthetic:second:invalid")
        #expect(throws: StoreError.invalidTokenCounts) {
            try store.write([.event(discarded), .tokens(invalid)])
        }
        #expect(try store.events(in: secondKey).isEmpty)

        let secondEvent = EventRecord(session: secondKey, sequence: 2, timestamp: 300, kind: .user,
                                      text: "second synthetic message", dedupeKey: "synthetic:second:event")
        let secondUsage = TokenEvent(session: secondKey, timestamp: 300, model: "synthetic",
                                     counts: .init(inputFresh: 1, cacheRead: 2, output: 8),
                                     dedupeKey: "synthetic:second:tokens")
        try store.write([.event(secondEvent), .tokens(secondUsage)])
        #expect(try store.events(in: first.key) == [firstEvent])
        #expect(try store.events(in: secondKey) == [secondEvent])
        let usage = try store.databasePool.read { db -> [String: TokenCounts] in
            let rows = try Row.fetchAll(db, sql: """
                SELECT s.native_id,t.input_fresh,t.cache_read,t.cache_write,t.cache_write_1h,t.output,t.reasoning
                FROM token_events t JOIN sessions s ON s.id=t.session_id
                """)
            return Dictionary(uniqueKeysWithValues: rows.map { row in
                (row["native_id"] as String, TokenCounts(inputFresh: row["input_fresh"], cacheRead: row["cache_read"],
                    cacheWrite: row["cache_write"], cacheWrite1h: row["cache_write_1h"],
                    output: row["output"], reasoning: row["reasoning"]))
            })
        }
        #expect(usage == [first.key.nativeID: firstUsage.counts, secondKey.nativeID: secondUsage.counts])
    }
}

@Test("ADP-3: source/file/checkpoint and normalized writes are idempotent and preserve row identity")
func idempotentWrites() throws {
    try withStore { store, _ in
        let session = try seed(store)
        let file = SourceFile(sourceID: session.sourceID, relativePath: "synthetic.jsonl", role: .session)
        let fileID = try store.upsertFile(file, checkpoint: nil)
        let checkpoint = Checkpoint(inode: 17, size: 500, offset: 450, parserVersion: 2,
                                    sequence: 7, previousTimestamp: 1234)
        #expect(try store.upsertFile(file, checkpoint: checkpoint) == fileID)
        #expect(try store.checkpoint(for: fileID) == checkpoint)
        let event = EventRecord(session: session.key, sequence: 4, timestamp: 100,
                                kind: .assistant, text: "Synthetic response", dedupeKey: "synthetic:e1")
        let token = TokenEvent(session: session.key, timestamp: 100, model: "synthetic-model",
                               counts: .init(inputFresh: 11, cacheRead: 23, cacheWrite: 5,
                                             cacheWrite1h: 7, output: 13, reasoning: 3), dedupeKey: "synthetic:t1")
        try store.write([.session(session), .event(event), .tokens(token)])
        let original = try store.events(in: session.key)
        try store.write([.session(session), .event(event), .tokens(token)])
        #expect(try store.events(in: session.key) == original)
        try store.databasePool.read { db throws -> Void in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM token_events") == 1)
            #expect(try Int.fetchOne(db, sql: "SELECT input_fresh + cache_read + cache_write + cache_write_1h + output FROM token_events") == 59)
        }
    }
}

@Test("ADP-3: re-registering an unchanged file writes nothing, and a role change still applies")
func unchangedFileRegistrationDoesNotWrite() throws {
    try withStore { store, _ in
        let session = try seed(store)
        var file = SourceFile(sourceID: session.sourceID, relativePath: "synthetic.jsonl", role: .session)
        let fileID = try store.upsertFile(file, checkpoint: nil)
        func changes() -> Int { store.databasePool.writeWithoutTransaction { $0.totalChangesCount } }
        let before = changes()
        #expect(try store.upsertFile(file, checkpoint: nil) == fileID)
        #expect(changes() == before)
        file.role = .subagent
        #expect(try store.upsertFile(file, checkpoint: nil) == fileID)
        #expect(changes() > before)
        let role = try store.databasePool.read {
            try String.fetchOne($0, sql: "SELECT role FROM source_files WHERE id=?", arguments: [fileID])
        }
        #expect(role == "subagent")
    }
}

@Test("FR-SRC-2: a discovery pass rereads files an older parser or a failed import left behind")
func staleSourceFilesNeedAnotherPass() throws {
    try withStore { store, _ in
        let session = try seed(store)
        for (path, version) in [("current.jsonl", 3), ("older.jsonl", 2), ("failed.jsonl", 3)] {
            try store.upsertFile(.init(sourceID: session.sourceID, relativePath: path, role: .session, parserVersion: version),
                                 checkpoint: nil)
        }
        try store.recordSourceFileImportFailure(.init(sourceID: session.sourceID, relativePath: "failed.jsonl",
                                                      role: .session, parserVersion: 3))
        #expect(Set(try store.staleSourceFilePaths(sourceID: session.sourceID, parserVersion: 3)) ==
            ["older.jsonl", "failed.jsonl"])
    }
}

@Test("M0: a bad batch rolls back events and FTS together")
func atomicBatch() throws {
    try withStore { store, _ in
        let session = try seed(store)
        #expect(throws: (any Error).self) {
            try store.write([
                .event(.init(session: session.key, sequence: 0, timestamp: 1, kind: .user,
                             text: "rollbackneedle", dedupeKey: "synthetic:rollback")),
                .event(.init(session: .init(agent: .codex, nativeID: "missing"), sequence: 1,
                             timestamp: 2, kind: .user, text: "Synthetic", dedupeKey: "synthetic:missing"))
            ])
        }
        #expect(try store.events(in: session.key).isEmpty)
        try store.databasePool.read { db throws -> Void in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM events_fts WHERE events_fts MATCH 'rollbackneedle'") == 0)
        }
    }
}

@Test("ADP-3: a batch folds a session's runs and stores the same rows as saving each record in order")
func sessionRunsFoldWithoutChangingRows() throws {
    try withStore { store, directory in
        let sequential = try AgentStore(databaseURL: directory.appendingPathComponent("sequential.sqlite"))
        func prepare(_ target: AgentStore) throws -> (source: Int64, copilot: Int64, file: Int64) {
            let source = try target.upsertSource(Source(agent: .claudeCode, label: "Synthetic",
                                                        rootURL: URL(fileURLWithPath: "/synthetic/claude")))
            let copilot = try target.upsertSource(Source(agent: .copilot, label: "Synthetic",
                                                         rootURL: URL(fileURLWithPath: "/synthetic/copilot")))
            let file = try target.upsertFile(.init(sourceID: source, relativePath: "projects/p/main.jsonl", role: .session),
                                             checkpoint: nil)
            return (source, copilot, file)
        }
        let ids = try prepare(store)
        #expect(try prepare(sequential) == ids)
        let main = SessionKey(agent: .claudeCode, nativeID: "synthetic-main")
        let owner = SessionKey(agent: .claudeCode, nativeID: "synthetic-owner")
        let child = SessionKey(agent: .claudeCode, nativeID: "synthetic-child")
        let sibling = SessionKey(agent: .claudeCode, nativeID: "synthetic-sibling")
        let copilotChild = SessionKey(agent: .copilot, nativeID: "synthetic-copilot-child")
        let copilotParent = SessionKey(agent: .copilot, nativeID: "synthetic-copilot-parent")
        // Swift compares these spellings as one string; SQLite stores them as two rows.
        let composed = SessionKey(agent: .claudeCode, nativeID: "synthetic-\u{E9}")
        let decomposed = SessionKey(agent: .claudeCode, nativeID: "synthetic-e\u{301}")
        let nested = SessionKey(agent: .claudeCode, nativeID: "synthetic-nested")
        let late = SessionKey(agent: .claudeCode, nativeID: "synthetic-late")
        let lateParent = SessionKey(agent: .claudeCode, nativeID: "synthetic-late-parent")
        func session(_ key: SessionKey, file: Int64? = ids.file, environment: String = "Test",
                     _ change: (inout SessionRecord) -> Void = { _ in }) -> NormalizedRecord {
            var value = SessionRecord(key: key, sourceID: key.agent == .copilot ? ids.copilot : ids.source,
                                      fileID: file, environment: environment)
            change(&value)
            return .session(value)
        }
        func event(_ key: SessionKey, _ sequence: Int64) -> NormalizedRecord {
            .event(.init(session: key, sequence: sequence, timestamp: 100 + sequence, kind: .user,
                         text: "synthetic \(sequence)", dedupeKey: "synthetic:\(key.nativeID):\(sequence)"))
        }
        let records: [NormalizedRecord] = [
            session(child, file: nil) { $0.parentNativeID = main.nativeID; $0.startedAt = 50 },
            session(main) { $0.cwd = "/a"; $0.startedAt = 100; $0.lastEventAt = 100; $0.gitBranch = "main"; $0.contextWindow = 7 },
            event(main, 0),
            session(main) {
                $0.startedAt = 90; $0.lastEventAt = 150; $0.model = "m1"; $0.status = .running
                $0.contextWindow = 1000; $0.contextUsed = 500; $0.contextModel = "m1"
            },
            session(owner, file: nil) { $0.referenceOnly = true; $0.startedAt = 10 },
            event(owner, 1),
            session(owner, file: nil) { $0.referenceOnly = true; $0.startedAt = 5; $0.cwd = "/x" },
            session(main) { $0.cwd = "/b"; $0.lastEventAt = 140; $0.contextWindow = 999; $0.cliVersion = "2" },
            session(main, environment: "Other") { $0.lastEventAt = 160 },
            session(main) { $0.cwd = "/c"; $0.title = "Synthetic" },
            event(main, 2),
            // A resolved parent link is never replaced, so naming another parent starts a new run.
            session(sibling, file: nil) { $0.parentNativeID = main.nativeID },
            session(sibling, file: nil) { $0.parentNativeID = owner.nativeID },
            // Saving a Copilot parent does not resolve its waiting child; the child's next record does.
            session(copilotChild, file: nil) { $0.parentNativeID = copilotParent.nativeID },
            session(copilotParent, file: nil),
            session(copilotChild, file: nil) { $0.parentNativeID = copilotParent.nativeID },
            // Byte-different ids are different rows and different parents.
            session(composed, file: nil) { $0.startedAt = 20 },
            event(composed, 3),
            session(decomposed, file: nil) { $0.startedAt = 30 },
            event(decomposed, 4),
            session(nested, file: nil) { $0.parentNativeID = composed.nativeID },
            session(nested, file: nil) { $0.parentNativeID = decomposed.nativeID },
            // A record that names no parent leaves a waiting link for the parent's own save to resolve.
            session(late, file: nil),
            session(lateParent, file: nil),
            session(late, file: nil) { $0.parentNativeID = "synthetic-absent" },
        ]
        let folded = AgentStore.coalescingSessionRuns(records)
        #expect(folded.count { if case .session = $0 { true } else { false } } == 17)
        #expect(folded.filter { if case .session = $0 { false } else { true } } ==
            records.filter { if case .session = $0 { false } else { true } })

        let checkpoint = Checkpoint(inode: 7, size: 1, offset: 1, parserVersion: 1, sequence: 0,
                                    previousTimestamp: nil, device: 3)
        let waiting = session(late, file: nil) { $0.parentNativeID = lateParent.nativeID }
        try store.write([waiting], fileID: ids.file, checkpoint: checkpoint)
        try sequential.write([waiting], fileID: ids.file, checkpoint: checkpoint)
        try store.write(records, fileID: ids.file, checkpoint: checkpoint)
        for record in records { try sequential.write([record], fileID: ids.file, checkpoint: checkpoint) }
        // Compare text as stored bytes; Swift's string equality would match the two spellings.
        func exact(_ value: DatabaseValue) -> DatabaseValue {
            guard case .string(let text) = value.storage else { return value }
            return Data(text.utf8).databaseValue
        }
        func rows(_ target: AgentStore) throws -> [[String: DatabaseValue]] {
            try target.databasePool.read { db in
                try Row.fetchAll(db, sql: """
                    SELECT s.*, p.native_id AS parent_native FROM sessions s
                    LEFT JOIN sessions p ON p.id=s.parent_session_id ORDER BY s.agent,s.native_id
                    """).map { row in
                    Dictionary(uniqueKeysWithValues: row.columnNames.filter { $0 != "id" && $0 != "parent_session_id" }
                        .map { ($0, exact(row[$0])) })
                }
            }
        }
        let batched = try rows(store)
        let reference = try rows(sequential)
        #expect(batched.count == 11)
        #expect(batched == reference)
        func parent(of key: SessionKey) -> DatabaseValue? {
            batched.first { $0["native_id"] == exact(key.nativeID.databaseValue) }?["parent_native"]
        }
        #expect(parent(of: child) == exact(main.nativeID.databaseValue))
        #expect(parent(of: sibling) == exact(main.nativeID.databaseValue))
        #expect(parent(of: copilotChild) == exact(copilotParent.nativeID.databaseValue))
        #expect(parent(of: nested) == exact(composed.nativeID.databaseValue))
        #expect(parent(of: late) == exact(lateParent.nativeID.databaseValue))
    }
}

@Test("M0: external-content FTS triggers track insert, update, delete and session cascade")
func ftsTriggers() throws {
    try withStore { store, _ in
        let session = try seed(store)
        var event = EventRecord(session: session.key, sequence: 0, timestamp: 1, kind: .toolCall,
                                toolName: "oldtoolneedle", text: "oldneedle", dedupeKey: "synthetic:fts")
        try store.write([.event(event)])
        event.text = "newneedle"
        event.toolName = "newtoolneedle"
        try store.write([.event(event)])
        try store.databasePool.write { db in
            func matches(_ text: String) throws -> Int {
                try Int.fetchOne(db, sql: "SELECT count(*) FROM events_fts WHERE events_fts MATCH ?", arguments: [text]) ?? -1
            }
            #expect(try matches("oldneedle") == 0)
            #expect(try matches("newneedle") == 1)
            #expect(try matches("oldtoolneedle") == 0)
            #expect(try matches("newtoolneedle") == 1)
            try db.execute(sql: "DELETE FROM events")
            #expect(try matches("newneedle") == 0)
        }
        try store.write([.event(event)])
        try store.databasePool.write { db in
            try db.execute(sql: "DELETE FROM sessions")
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM events_fts WHERE events_fts MATCH 'newneedle'") == 0)
            try db.execute(sql: "INSERT INTO events_fts(events_fts, rank) VALUES('integrity-check', 1)")
        }
    }
}

@Test("FR-SRC-1/2: source settings/bookmarks upsert without replacing child rows")
func sourceSettings() throws {
    try withStore { store, _ in
        let session = try seed(store)
        var source = try #require(store.sources().first)
        source.label = "Synthetic renamed"
        source.access = .bookmark(Data([7, 8, 9]))
        source.environmentRules = [.init(field: "model_provider", equals: "synthetic", environment: "Test")]
        source.pathMappings = [.init(from: "/workspace", to: "/synthetic")]
        #expect(try store.upsertSource(source) == session.sourceID)
        #expect(try store.sources() == [source])
        try store.databasePool.read { db throws -> Void in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM sessions") == 1)
        }
    }
}

@Test("ADP-2/3/4/5: events and durable progress commit together; metadata refresh preserves parser version")
func atomicProgress() throws {
    try withStore { store, _ in
        let session = try seed(store)
        var file = SourceFile(sourceID: session.sourceID, relativePath: "synthetic.jsonl", role: .session)
        let first = Checkpoint(inode: 1, size: 100, offset: 50, parserVersion: 1, sequence: 0, previousTimestamp: 100)
        let fileID = try store.upsertFile(file, checkpoint: first)
        file.parserVersion = 2
        try store.upsertFile(file, checkpoint: nil)
        #expect(try store.checkpoint(for: fileID) == first)
        let event = EventRecord(session: session.key, sequence: 1, timestamp: 50,
                                kind: .unknown, text: "Synthetic unknown", dedupeKey: "synthetic:progress")
        let invalid = Checkpoint(inode: 1, size: 100, offset: 101, parserVersion: 2, sequence: 1, previousTimestamp: 50)
        #expect(throws: StoreError.invalidCheckpoint) {
            try store.write([.event(event)], fileID: fileID, checkpoint: invalid)
        }
        #expect(try store.checkpoint(for: fileID) == first)
        #expect(try store.events(in: session.key).isEmpty)
        let final = Checkpoint(inode: 1, size: 100, offset: 99, parserVersion: 2, sequence: 1, previousTimestamp: 50)
        try store.write([.event(event)], fileID: fileID, checkpoint: final)
        #expect(try store.checkpoint(for: fileID) == final)
        #expect(try store.events(in: session.key) == [event])
        #expect(throws: StoreError.invalidRelativePath) {
            try store.upsertFile(.init(sourceID: session.sourceID, relativePath: "../synthetic", role: .session), checkpoint: nil)
        }
    }
}

@Test("ADP-3: copied history keeps its original owner; same-session corrections update exactly one token row")
func dedupeOwnership() throws {
    try withStore { store, _ in
        let original = try seed(store)
        var copy = original
        copy.key.nativeID = "synthetic-resumed"
        let event = EventRecord(session: original.key, sequence: 2, timestamp: 10, kind: .assistant,
                                text: "Synthetic original", dedupeKey: "synthetic:shared-event")
        var usage = TokenEvent(session: original.key, timestamp: 10, counts: .init(output: 5), dedupeKey: "synthetic:shared-usage")
        try store.write([.session(copy), .event(event), .tokens(usage)])
        var copied = event
        copied.session = copy.key
        usage.session = copy.key
        try store.write([.event(copied), .tokens(usage)])
        #expect(try store.events(in: original.key) == [event])
        #expect(try store.events(in: copy.key).isEmpty)
        usage.session = original.key
        usage.counts.output = 7
        try store.write([.tokens(usage)])
        try store.databasePool.read { db throws -> Void in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM token_events") == 1)
            #expect(try Int.fetchOne(db, sql: "SELECT sum(output) FROM token_events") == 7)
        }
        usage.counts.reasoning = 8
        #expect(throws: StoreError.invalidTokenCounts) { try store.write([.tokens(usage)]) }
    }
}

@Test("ADP-5: transcript order follows sequence even when timestamps regress")
func fileOrder() throws {
    try withStore { store, _ in
        let session = try seed(store)
        let first = EventRecord(session: session.key, sequence: 0, timestamp: 200, kind: .user,
                                text: "Synthetic first", dedupeKey: "synthetic:order0")
        let last = EventRecord(session: session.key, sequence: 1, timestamp: 100, kind: .assistant,
                               text: "Synthetic last", dedupeKey: "synthetic:order1")
        try store.write([.event(last), .event(first)])
        #expect(try store.events(in: session.key) == [first, last])
    }
}
