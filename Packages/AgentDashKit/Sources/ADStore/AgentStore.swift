import Foundation
import GRDB
import ADCore
import Synchronization

/// Store errors deliberately omit paths, record contents, and bookmark bytes.
public enum StoreError: Error, Equatable, Sendable {
    case exclusionPolicyChanged
    case invalidLocation, invalidRelativePath, invalidCheckpoint, invalidTokenCounts, invalidCustomSource
    case missingSession, missingFile, missingSource, invalidStoredValue, missingMigration, staleCheckpoint
    case invalidTranscriptChannel, invalidRateLimit
    case pricingSuperseded, invalidUsageRedline
}

/// A duplicate choice leaves the existing source and all of its children intact.
public enum CustomSourceRegistration: Equatable, Sendable {
    case added(Int64)
    case alreadyRegistered(Int64)
    case pathConflict
}

public enum SourceAccessRenewal: Equatable, Sendable {
    case renewed, wrongDirectory, pathConflict
}

/// App-owned WAL database. The caller must supply a URL in its own container (or a
/// synthetic test directory), never an agent database. No source URL is opened here.
/// All SQL and GRDB types stay inside ADStore; synchronous calls belong off the UI actor.
public final class AgentStore: Sendable {
    let databasePool: DatabasePool
    let tokenQuoter = Mutex<ActiveTokenQuoter?>(nil)
    let usageChartIdentity = UUID()

    /// Open an app-owned database, register the tokenizer on every connection, then migrate.
    public init(databaseURL: URL) throws {
        guard databaseURL.isFileURL else { throw StoreError.invalidLocation }
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.prepareDatabase { db in
            db.add(tokenizer: AgentDashTokenizer.self)
            db.add(function: SessionTitleRules.meaningfulPrompt)
        }
        databasePool = try DatabasePool(path: databaseURL.path, configuration: config)
        guard let url = Bundle.module.url(forResource: "v1", withExtension: "sql") else {
            throw StoreError.missingMigration
        }
        let schema = try String(contentsOf: url, encoding: .utf8)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in try db.execute(sql: schema) }
        migrator.registerMigration("v2_jsonl_checkpoint") { db in
            try db.execute(sql: """
                ALTER TABLE source_files ADD COLUMN device INTEGER;
                ALTER TABLE source_files ADD COLUMN decoder_state BLOB;
                """)
        }
        migrator.registerMigration("v3_session_parent_hint") { db in
            try db.execute(sql: """
                ALTER TABLE sessions ADD COLUMN parent_native_id TEXT;
                CREATE INDEX sessions_parent_hint ON sessions(agent, parent_native_id)
                WHERE parent_native_id IS NOT NULL;
                """)
        }
        migrator.registerMigration("v4_codex_index") { db in
            try db.execute(sql: """
                ALTER TABLE sessions ADD COLUMN model_provider TEXT;
                ALTER TABLE events ADD COLUMN transcript_channel TEXT
                    CHECK (transcript_channel IN ('preferred','fallback'));
                CREATE INDEX events_transcript_channel ON events(session_id, transcript_channel)
                    WHERE transcript_channel IS NOT NULL;
                """)
        }
        for name in ["v9_token_minutes", "v10_usage_readouts", "v11_token_quotes",
                     "v12_cache_savings", "v13_usage_chart_changes", "status_inference", "copilot_accounting"] {
            guard let resource = Bundle.module.url(forResource: name, withExtension: "sql")
            else { throw StoreError.missingMigration }
            let migrationSQL = try String(contentsOf: resource, encoding: .utf8)
            migrator.registerMigration(name) { db in try db.execute(sql: migrationSQL) }
        }
        migrator.registerMigration("source_root_identity") { db in
            try db.execute(sql: """
                CREATE TABLE source_root_identities (
                    source_id INTEGER PRIMARY KEY REFERENCES sources(id) ON DELETE CASCADE,
                    volume TEXT NOT NULL, inode INTEGER NOT NULL,
                    birth_seconds INTEGER NOT NULL, birth_nanoseconds INTEGER NOT NULL
                );
                CREATE INDEX source_root_identity_lookup ON source_root_identities(volume,inode,birth_seconds,birth_nanoseconds);
                CREATE TRIGGER source_root_identity_permission_changed
                AFTER UPDATE OF access_kind,bookmark ON sources
                WHEN old.access_kind IS NOT new.access_kind OR old.bookmark IS NOT new.bookmark
                BEGIN
                    DELETE FROM source_root_identities WHERE source_id=new.id;
                END;
                """)
        }
        migrator.registerMigration("context_measurement_model") { db in
            try db.execute(sql: "ALTER TABLE sessions ADD COLUMN context_model TEXT")
        }
        migrator.registerMigration("source_removal") { db in
            try db.execute(sql: "ALTER TABLE sources ADD COLUMN removed INTEGER NOT NULL DEFAULT 0")
        }
        migrator.registerMigration("saved_search_sidebar_filter") { db in
            try db.execute(sql: """
                ALTER TABLE saved_searches ADD COLUMN sidebar_field TEXT;
                ALTER TABLE saved_searches ADD COLUMN sidebar_value TEXT;
                """)
        }
        guard let exclusions = Bundle.module.url(forResource: "session_exclusions", withExtension: "sql")
        else { throw StoreError.missingMigration }
        let exclusionSQL = try String(contentsOf: exclusions, encoding: .utf8)
        migrator.registerMigration("session_exclusions") { db in try db.execute(sql: exclusionSQL) }
        guard let retention = Bundle.module.url(forResource: "archive_retention", withExtension: "sql")
        else { throw StoreError.missingMigration }
        let retentionSQL = try String(contentsOf: retention, encoding: .utf8)
        migrator.registerMigration("archive_retention") { db in try db.execute(sql: retentionSQL) }
        migrator.registerMigration("tool_output_archive") { db in
            try db.execute(sql: """
                ALTER TABLE events ADD COLUMN tool_output_origin TEXT;
                CREATE INDEX events_blob_vacuum ON events(blob_id) WHERE blob_id IS NOT NULL;
                CREATE TRIGGER events_release_replaced_blob AFTER UPDATE OF blob_id ON events
                WHEN OLD.blob_id IS NOT NULL AND OLD.blob_id IS NOT NEW.blob_id BEGIN
                    DELETE FROM blobs WHERE id=OLD.blob_id AND NOT EXISTS(SELECT 1 FROM events WHERE blob_id=OLD.blob_id);
                END;
                CREATE TRIGGER events_release_deleted_blob AFTER DELETE ON events WHEN OLD.blob_id IS NOT NULL BEGIN
                    DELETE FROM blobs WHERE id=OLD.blob_id AND NOT EXISTS(SELECT 1 FROM events WHERE blob_id=OLD.blob_id);
                END;
                """)
        }
        migrator.registerMigration("session_record_identity") { db in
            try db.execute(sql: """
                ALTER TABLE sessions ADD COLUMN record_device INTEGER;
                ALTER TABLE sessions ADD COLUMN record_inode INTEGER;
                ALTER TABLE source_files ADD COLUMN confirm_session_identity INTEGER NOT NULL DEFAULT 0;
                UPDATE source_files SET confirm_session_identity=1
                WHERE state<>'gone' AND role IN ('session','subagent') AND id IN (
                    SELECT file_id FROM sessions WHERE file_id IS NOT NULL AND source_deleted_at IS NULL
                );
                """)
        }
        migrator.registerMigration("running_session_activity") { db in
            try db.execute(sql: """
                ALTER TABLE sessions ADD COLUMN activity_action TEXT;
                ALTER TABLE sessions ADD COLUMN activity_call_event_id INTEGER;
                ALTER TABLE sessions ADD COLUMN activity_started_at INTEGER;
                ALTER TABLE sessions ADD COLUMN activity_last_event_at INTEGER;
                UPDATE sessions SET status_dirty=1,status_revision=status_revision+1 WHERE status='running';
                """)
        }
        migrator.registerMigration("transcript_tool_pairs") { db in
            // Reuse normalized metadata. The virtual key does not duplicate
            // stored command/result text or require replaying source files.
            try db.execute(sql: """
                ALTER TABLE events ADD COLUMN transcript_tool_id TEXT GENERATED ALWAYS AS (
                    CASE WHEN kind IN ('tool_call','tool_result')
                        AND length(CAST(meta_json AS BLOB))<=16384 AND json_valid(meta_json)
                    THEN CASE
                        WHEN json_type(meta_json,'$.child_activity') IS 'true' THEN NULL
                        WHEN json_type(meta_json,'$.call_id') NOT IN ('text','null') THEN NULL
                        WHEN json_type(meta_json,'$.tool_use_id') NOT IN ('text','null') THEN NULL
                        WHEN json_type(meta_json,'$.call_id')='text' AND json_type(meta_json,'$.tool_use_id')='text'
                            AND (meta_json ->> '$.call_id') IS NOT (meta_json ->> '$.tool_use_id') THEN NULL
                        WHEN length(CAST(coalesce(meta_json ->> '$.call_id',meta_json ->> '$.tool_use_id') AS BLOB)) BETWEEN 1 AND 512
                            AND instr(coalesce(meta_json ->> '$.call_id',meta_json ->> '$.tool_use_id'),char(0))=0
                        THEN coalesce(meta_json ->> '$.call_id',meta_json ->> '$.tool_use_id')
                    END END
                ) VIRTUAL;
                CREATE INDEX events_transcript_tool_pair ON events(session_id,transcript_tool_id,kind,seq,id)
                    WHERE transcript_tool_id IS NOT NULL;
                """)
        }
        migrator.registerMigration("original_tool_input") { db in
            try db.execute(sql: "ALTER TABLE events ADD COLUMN tool_input_origin TEXT")
        }
        migrator.registerMigration("structured_tool_actions") { db in
            guard let file = Bundle.module.url(forResource: "structured_tool_actions", withExtension: "sql") else {
                throw StoreError.missingMigration
            }
            try db.execute(sql: String(contentsOf: file, encoding: .utf8))
        }
        migrator.registerMigration("project_usage_scope_edges") { db in
            try db.execute(sql: "CREATE INDEX retained_archive_usage_scope_time ON retained_archive_usage(scope_id,ts)")
        }
        migrator.registerMigration("project_pin_preferences") { db in
            try ProjectPinPreferences.migrate(db)
        }
        migrator.registerMigration("live_topic_index") { db in
            guard let resource = Bundle.module.url(forResource: "live_topics", withExtension: "sql") else {
                throw StoreError.missingMigration
            }
            try db.execute(sql: String(contentsOf: resource, encoding: .utf8))
        }
        migrator.registerMigration("session_usage_rollup") { db in
            guard let resource = Bundle.module.url(forResource: "session_usage_rollup", withExtension: "sql") else {
                throw StoreError.missingMigration
            }
            try db.execute(sql: String(contentsOf: resource, encoding: .utf8))
        }
        migrator.registerMigration("inherited_transcript") { db in
            guard let resource = Bundle.module.url(forResource: "inherited_transcript", withExtension: "sql") else {
                throw StoreError.missingMigration
            }
            try db.execute(sql: String(contentsOf: resource, encoding: .utf8))
        }
        migrator.registerMigration("session_titles") { db in
            guard let resource = Bundle.module.url(forResource: "session_titles", withExtension: "sql") else {
                throw StoreError.missingMigration
            }
            try db.execute(sql: String(contentsOf: resource, encoding: .utf8))
        }
        migrator.registerMigration("usage_cost_peak_index") { db in
            try db.execute(sql: """
                CREATE INDEX token_usage_scope_peak_cost ON token_usage_scope(agent,cost_micro_usd DESC,bucket)
                WHERE grain=1 AND precision='call' AND volume>unpriced_tokens
                """)
        }
        migrator.registerMigration("exclusion_source_identity") { db in
            try db.execute(sql: """
                ALTER TABLE session_exclusion_keys ADD COLUMN source_id INTEGER;
                """)
        }
        migrator.registerMigration("reapply_mapped_workspace_exclusions", foreignKeyChecks: .immediate) { db in
            // Older versions could miss saved exclusions when a recorded
            // workspace needed normalization before applying its mapping.
            // Use the ordinary foreign-key cascades for these row deletions.
            let policy = try SessionExclusionPolicy.read(db)
            guard !policy.patterns.isEmpty else { return }
            var gate = try SessionExclusionGate(policy: policy)
            try gate.removeExistingMatches(db: db)
            try gate.removeRetainedMatches(db: db)
            try gate.finishRemovals(db: db)
            try UsageChartChanges.publish(db)
        }
        migrator.registerMigration("session_parent_indexes", foreignKeyChecks: .immediate) { db in
            // Each deleted session checks both self references; without an
            // index, clear and expiry scan `sessions` once per deleted row.
            // Adding an index cannot violate a foreign key, so skip GRDB's
            // deferred whole-database check on upgrade.
            try db.execute(sql: """
                CREATE INDEX sessions_parent ON sessions(parent_session_id) WHERE parent_session_id IS NOT NULL;
                CREATE INDEX sessions_resumed_from ON sessions(resumed_from_session_id) WHERE resumed_from_session_id IS NOT NULL;
                """)
        }
        migrator.registerMigration("source_resume_indexing", foreignKeyChecks: .immediate) { db in
            // DEV-109: a source the user started and did not stop resumes at
            // launch. Existing sources start unset; adding a column with a
            // constant default cannot violate a foreign key.
            try db.execute(sql: "ALTER TABLE sources ADD COLUMN resume_indexing INTEGER NOT NULL DEFAULT 0")
        }
        try migrator.migrate(databasePool)
    }

    /// Upsert by (agent, root path); returns the stable row ID and never replaces children.
    @discardableResult
    public func upsertSource(_ source: Source) throws -> Int64 {
        guard case .added(let id) = try saveSource(source, registration: nil) else {
            throw StoreError.invalidStoredValue
        }
        return id
    }

    /// First-run discovery must not reactivate a previously removed source.
    public func installDefaultSources(_ defaults: [Source]) throws {
        guard defaults.allSatisfy({ $0.access == .defaultLocation && Source.isLocalRoot($0.rootURL) }) else {
            throw StoreError.invalidLocation
        }
        try databasePool.write { db in
            for source in defaults {
                try db.execute(sql: """
                    INSERT INTO sources(agent,label,root_path,environment,access_kind,enabled)
                    VALUES(?,?,?,?,'default_location',?) ON CONFLICT(agent,root_path) DO NOTHING
                    """, arguments: [source.agent.rawValue, source.label, source.rootURL.standardizedFileURL.path,
                                      source.environment, source.enabled])
            }
        }
    }

    /// Register a selected local root. The caller supplies its observed identity
    /// and optionally an older authorized source observed to refer to that root.
    /// `occupiedPath` identifies a saved path whose current occupant matched
    /// the selected identity, even when the two path spellings differ.
    /// The store validates both source snapshots without opening either path.
    public func registerCustomSource(_ source: Source, identity: SourceRootIdentity,
                                     existing: Source? = nil, occupiedPath: Source? = nil) throws -> CustomSourceRegistration {
        guard Source.isLocalRoot(source.rootURL) else { throw StoreError.invalidLocation }
        guard case .bookmark(let data) = source.access, !data.isEmpty,
              !source.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !source.environment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw StoreError.invalidCustomSource }
        return try saveSource(source, registration: (identity, existing, occupiedPath))
    }

    /// Refresh an existing source by ID and directory identity. The caller
    /// reads filesystem metadata and supplies an opaque read-only bookmark.
    /// Legacy custom rows need independent evidence from their old bookmark.
    /// A live match at the saved path preserves its spelling; it does not
    /// substitute for a custom source's identity or its old bookmark.
    public func renewSourceAccess(_ source: Source, selectedRoot: URL, identity: SourceRootIdentity,
                                  bookmark: Data, legacyBookmarkIdentity: SourceRootIdentity? = nil,
                                  savedPathIdentity: SourceRootIdentity? = nil)
    throws -> SourceAccessRenewal {
        guard Source.isLocalRoot(selectedRoot) else { throw StoreError.invalidLocation }
        guard !bookmark.isEmpty else { throw StoreError.invalidCustomSource }
        let selectedPath = selectedRoot.standardizedFileURL.path
        let savedPath = source.rootURL.standardizedFileURL.path
        return try databasePool.write { db in
            let id = try Self.validateObservedSource(source, for: source.agent, db: db)
            let storedMatch = try Bool.fetchOne(db, sql: """
                SELECT volume=? AND inode=? AND birth_seconds=? AND birth_nanoseconds=?
                FROM source_root_identities WHERE source_id=?
                """, arguments: [identity.volume.uuidString, identity.inode,
                                  identity.birthSeconds, identity.birthNanoseconds, id])
            let matches: Bool
            if let storedMatch {
                matches = storedMatch
            } else {
                switch source.access {
                case .defaultLocation: matches = selectedPath.utf8.elementsEqual(savedPath.utf8) || savedPathIdentity == identity
                case .bookmark: matches = legacyBookmarkIdentity == identity
                }
            }
            guard matches else { return .wrongDirectory }
            if try Int.fetchOne(db, sql: "SELECT 1 FROM sources WHERE agent=? AND root_path=? AND id<>?",
                                arguments: [source.agent.rawValue, selectedPath, id]) != nil { return .pathConflict }
            let root = savedPathIdentity == identity ? savedPath : selectedPath
            try db.execute(sql: "UPDATE sources SET root_path=?, access_kind='bookmark', bookmark=? WHERE id=?",
                           arguments: [root, bookmark, id])
            // The general permission-change trigger invalidates old identity
            // metadata. Restore the verified identity in the same transaction.
            try Self.saveRootIdentity(identity, for: id, db: db)
            return .renewed
        }
    }

    private func saveSource(_ source: Source, registration: (identity: SourceRootIdentity, existing: Source?, occupiedPath: Source?)?)
    throws -> CustomSourceRegistration {
        guard source.rootURL.isFileURL else { throw StoreError.invalidLocation }
        let root = source.rootURL.standardizedFileURL.path
        let mappings = String(decoding: try JSONEncoder().encode(source.pathMappings), as: UTF8.self)
        let rules = String(decoding: try JSONEncoder().encode(source.environmentRules), as: UTF8.self)
        let kind: String
        let bookmark: Data?
        switch source.access {
        case .defaultLocation: kind = "default_location"; bookmark = nil
        case .bookmark(let data): kind = "bookmark"; bookmark = data
        }
        let conflict = registration == nil ? """
            DO UPDATE SET label=excluded.label, environment=excluded.environment, path_mappings_json=excluded.path_mappings_json,
            env_rules_json=excluded.env_rules_json, access_kind=excluded.access_kind, bookmark=excluded.bookmark, enabled=excluded.enabled
            WHERE sources.removed=0
            """ : """
            DO UPDATE SET access_kind=excluded.access_kind, bookmark=excluded.bookmark, enabled=1, removed=0, resume_indexing=0
            WHERE sources.removed=1
            """
        return try databasePool.write { db in
            if let registration {
                let identity = registration.identity
                if let id = try Int64.fetchOne(db, sql: """
                    SELECT s.id FROM source_root_identities r JOIN sources s ON s.id=r.source_id
                    WHERE s.agent=? AND r.volume=? AND r.inode=? AND r.birth_seconds=? AND r.birth_nanoseconds=?
                    AND s.removed=0 ORDER BY s.id LIMIT 1
                    """, arguments: [source.agent.rawValue, identity.volume.uuidString, identity.inode,
                                      identity.birthSeconds, identity.birthNanoseconds]) { return .alreadyRegistered(id) }
                if let existing = registration.existing {
                    let id = try Self.validateObservedSource(existing, for: source.agent, db: db)
                    // A resolved bookmark can identify a legacy row, but cannot
                    // override a known, different stored directory identity.
                    if try Int.fetchOne(db, sql: "SELECT 1 FROM source_root_identities WHERE source_id=?",
                                        arguments: [id]) == nil { return .alreadyRegistered(id) }
                }
                if let occupiedPath = registration.occupiedPath {
                    _ = try Self.validateObservedSource(occupiedPath, for: source.agent, db: db)
                    return .pathConflict
                }
            }
            try db.execute(sql: """
                INSERT INTO sources(agent,label,root_path,environment,path_mappings_json,env_rules_json,access_kind,bookmark,enabled)
                VALUES (?,?,?,?,?,?,?,?,?) ON CONFLICT(agent,root_path) \(conflict)
                """, arguments: [source.agent.rawValue, source.label, root,
                                  source.environment, mappings, rules, kind, bookmark, source.enabled])
            if registration != nil, db.changesCount == 0 { return .pathConflict }
            guard let id = try Int64.fetchOne(db, sql: "SELECT id FROM sources WHERE agent=? AND root_path=?",
                                              arguments: [source.agent.rawValue, root]) else {
                throw StoreError.invalidStoredValue
            }
            if let identity = registration?.identity {
                try Self.saveRootIdentity(identity, for: id, db: db)
            }
            return .added(id)
        }
    }

    private static func saveRootIdentity(_ identity: SourceRootIdentity, for id: Int64, db: Database) throws {
        try db.execute(sql: """
            INSERT INTO source_root_identities(source_id,volume,inode,birth_seconds,birth_nanoseconds)
            VALUES(?,?,?,?,?) ON CONFLICT(source_id) DO UPDATE SET volume=excluded.volume, inode=excluded.inode,
                birth_seconds=excluded.birth_seconds, birth_nanoseconds=excluded.birth_nanoseconds
            """, arguments: [id, identity.volume.uuidString, identity.inode, identity.birthSeconds, identity.birthNanoseconds])
    }

    private static func validateObservedSource(_ source: Source, for agent: AgentKind, db: Database) throws -> Int64 {
        guard source.agent == agent, let id = source.id else { throw StoreError.invalidCustomSource }
        let (kind, bookmark): (String, Data?)
        switch source.access {
        case .defaultLocation: (kind, bookmark) = ("default_location", nil)
        case .bookmark(let data): (kind, bookmark) = ("bookmark", data)
        }
        let valid = try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM sources WHERE id=? AND agent=? AND root_path=? AND removed=0 AND access_kind=? AND bookmark IS ?)
            """, arguments: [id, agent.rawValue, source.rootURL.standardizedFileURL.path, kind, bookmark])
        guard valid == true else { throw StoreError.invalidCustomSource }
        return id
    }

    /// Load source settings/bookmarks. This does not resolve or access the source directories.
    public func sources() throws -> [Source] {
        try databasePool.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM sources WHERE removed=0 ORDER BY id").map(Self.decodeSource)
        }
    }

    /// Fetch identity only if the stored registration still matches this
    /// permission snapshot. No bookmark resolution or source reads here.
    public func registeredRootIdentity(for source: Source) throws -> SourceRootIdentity? {
        try databasePool.read { db in
            let id = try Self.validateObservedSource(source, for: source.agent, db: db)
            guard let row = try Row.fetchOne(db, sql: """
                SELECT volume,inode,birth_seconds,birth_nanoseconds
                FROM source_root_identities WHERE source_id=?
                """, arguments: [id]) else { return nil }
            guard let volume = UUID(uuidString: row["volume"]) else { throw StoreError.invalidStoredValue }
            return .init(volume: volume, inode: row["inode"], birthSeconds: row["birth_seconds"],
                         birthNanoseconds: row["birth_nanoseconds"])
        }
    }

    static func decodeSource(_ row: Row) throws -> Source {
        guard let agent = AgentKind(rawValue: row["agent"]) else { throw StoreError.invalidStoredValue }
        let kind: String = row["access_kind"]
        let access: AccessKind
        switch kind {
        case "default_location": access = .defaultLocation
        case "bookmark":
            guard let data: Data = row["bookmark"] else { throw StoreError.invalidStoredValue }
            access = .bookmark(data)
        default: throw StoreError.invalidStoredValue
        }
        let mappings: String = row["path_mappings_json"]
        let rules: String = row["env_rules_json"]
        return Source(id: row["id"], agent: agent, label: row["label"],
                      rootURL: URL(fileURLWithPath: row["root_path"]), environment: row["environment"],
                      pathMappings: try JSONDecoder().decode([PathMapping].self, from: Data(mappings.utf8)),
                      environmentRules: try JSONDecoder().decode([EnvironmentRule].self, from: Data(rules.utf8)),
                      access: access, enabled: row["enabled"])
    }

    /// Register a relative file without opening it. A nil checkpoint preserves prior
    /// progress and parser version so ingestion can detect that reparsing is required.
    @discardableResult
    public func upsertFile(_ file: SourceFile, checkpoint: Checkpoint?) throws -> Int64 {
        guard !file.relativePath.isEmpty, !file.relativePath.hasPrefix("/"),
              !file.relativePath.split(separator: "/").contains("..") else { throw StoreError.invalidRelativePath }
        // An unchanged registration is a read. The no-op upsert below still counts
        // as a change and would wake source_files observers for every scanned file.
        if checkpoint == nil, let id = try databasePool.read({ db in
            try Int64.fetchOne(db, sql: """
                SELECT f.id FROM source_files f JOIN sources s ON s.id=f.source_id
                WHERE f.source_id=? AND f.rel_path=? AND f.role=? AND s.removed=0
                """, arguments: [file.sourceID, file.relativePath, file.role.rawValue])
        }) { return id }
        return try databasePool.write { db in
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM sources WHERE id=? AND removed=0)",
                                    arguments: [file.sourceID]) == true else { throw StoreError.missingSource }
            try db.execute(sql: """
                INSERT INTO source_files(source_id,rel_path,role,parser_version,state) VALUES(?,?,?,?,'ok')
                ON CONFLICT(source_id,rel_path) DO UPDATE SET role=excluded.role
                """, arguments: [file.sourceID, file.relativePath, file.role.rawValue, file.parserVersion])
            guard let id = try Int64.fetchOne(db, sql: "SELECT id FROM source_files WHERE source_id=? AND rel_path=?",
                                              arguments: [file.sourceID, file.relativePath]) else { throw StoreError.missingFile }
            if let checkpoint { try Self.save(checkpoint, fileID: id, db: db) }
            return id
        }
    }

    /// A file without an observed inode/size has no durable read checkpoint yet.
    public func checkpoint(for fileID: Int64) throws -> Checkpoint? {
        try databasePool.read { try Self.readCheckpoint(fileID, db: $0) }
    }

    /// Atomically persist ordered records and optional file progress. Dedupe-key conflicts
    /// update the same row within a session; copied history keeps its original owner.
    /// Usage and its estimated prices update atomically with the normalized rows.
    public func write(_ records: [NormalizedRecord], fileID: Int64? = nil, checkpoint: Checkpoint? = nil) throws {
        try databasePool.write { db in
            let policy = try SessionExclusionPolicy.read(db)
            let screened = try saveScreened(records, fileID: fileID, checkpoint: checkpoint, policy: policy, db: db)
            if let checkpoint {
                guard let fileID else { throw StoreError.missingFile }
                try Self.save(checkpoint, fileID: fileID, db: db,
                              replayWithoutDecoderState: screened.withheldInFile || screened.needsWorkspaceReplay)
            }
            try UsageChartChanges.publish(db)
        }
    }

    /// Commit parsed records only if the read position is still the expected
    /// one. This check is in the writer transaction to reject concurrent scans.
    @discardableResult
    public func commitFileBatch(_ records: [NormalizedRecord], for fileID: Int64,
                                from expected: Checkpoint?, to next: Checkpoint,
                                exclusionRevision: Int64? = nil,
                                startsAtBeginning: Bool = false) throws -> FileBatchCommit {
        try databasePool.write { db in
            guard try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM source_files f JOIN sources s ON s.id=f.source_id
                              WHERE f.id=? AND s.removed=0)
                """, arguments: [fileID]) == true else { throw StoreError.missingSource }
            guard try Self.readCheckpoint(fileID, db: db) == expected else {
                throw StoreError.staleCheckpoint
            }
            let policy = try SessionExclusionPolicy.read(db)
            if let exclusionRevision, exclusionRevision != policy.revision { throw StoreError.exclusionPolicyChanged }
            if startsAtBeginning {
                try db.cachedStatement(sql: "DELETE FROM inherited_transcript_items WHERE file_id=?")
                    .execute(arguments: [fileID])
            }
            let screened = try saveScreened(records, fileID: fileID, checkpoint: next, policy: policy, db: db)
            let persisted = try Self.save(next, fileID: fileID, db: db,
                                          replayWithoutDecoderState: screened.withheldInFile || screened.needsWorkspaceReplay)
            try UsageChartChanges.publish(db)
            return .init(checkpoint: persisted, needsWorkspaceReplay: screened.needsWorkspaceReplay)
        }
    }

    /// Forget the stored authorization while retaining the library and future
    /// same-path re-registration identity. Never operate on a source URL.
    public func removeRegisteredSource(_ id: Int64) throws {
        try databasePool.write { db in
            try db.execute(sql: """
                UPDATE sources SET removed=1,enabled=0,access_kind='default_location',bookmark=NULL,resume_indexing=0
                WHERE id=? AND removed=0
                """, arguments: [id])
            guard db.changesCount == 1 else { throw StoreError.missingSource }
        }
    }

    static func readCheckpoint(_ fileID: Int64, db: Database) throws -> Checkpoint? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM source_files WHERE id=?", arguments: [fileID]),
              (row["size"] as Int64?) != nil else { return nil }
        return decodeCheckpoint(row)
    }

    static func decodeCheckpoint(_ row: Row) -> Checkpoint {
        Checkpoint(inode: row["inode"], size: row["size"], offset: row["read_offset"],
                          parserVersion: row["parser_version"], sequence: row["last_seq"],
                          previousTimestamp: row["previous_ts"], device: row["device"],
                          modificationTimeNS: row["mtime_ns"], decoderState: row["decoder_state"],
                          unknownRecords: row["unknown_records"], sourceFileWasMissing: (row["state"] as String) == "gone")
    }

    private func saveScreened(_ records: [NormalizedRecord], fileID: Int64?, checkpoint: Checkpoint?,
                              policy: SessionExclusionPolicy, db: Database) throws -> SessionExclusionGate.Screened {
        let retainedScreened = try ArchiveRetentionStore.screen(records, db: db)
        let archiveWithheld = retainedScreened.count != records.count
        let recordIdentity: RecordIdentity?
        if let fileID, let device = checkpoint?.device, let inode = checkpoint?.inode {
            recordIdentity = .init(fileID: fileID, device: device, inode: inode)
        } else { recordIdentity = nil }
        if policy.patterns.isEmpty {
            try saveWithUsage(retainedScreened, fileID: fileID, recordIdentity: recordIdentity, db: db)
            return .init(records: retainedScreened, withheldInFile: archiveWithheld, needsWorkspaceReplay: false)
        }
        var gate = try SessionExclusionGate(policy: policy)
        let screened = try gate.screen(retainedScreened, fileID: fileID, db: db)
        try saveWithUsage(screened.records, fileID: fileID, recordIdentity: recordIdentity, db: db)
        try gate.finishRemovals(db: db)
        return .init(records: screened.records, withheldInFile: screened.withheldInFile || archiveWithheld,
                     needsWorkspaceReplay: screened.needsWorkspaceReplay)
    }

    private struct RecordIdentity {
        let fileID: Int64
        let device: Int64
        let inode: Int64
    }

    private func saveWithUsage(_ records: [NormalizedRecord], fileID: Int64?,
                               recordIdentity: RecordIdentity?, db: Database) throws {
        let quote = tokenQuoter.withLock { $0?.quote }
        var touchedUsage: Set<String> = []
        var copilotKeys: Set<CopilotAccounting.Key> = []
        var admittedClaudeFiles: Set<SessionKey> = []
        let redact = try IndexSecretRedaction.enabled(db)
        let includeThinking = try ThinkingPrivacy.enabled(db)
        // Check the previous owner before saving any session rows from this
        // batch. A replay must not take ownership and then remove another
        // physical file's placeholder.
        for case let .removeCopilotUsagePlaceholder(session, sourceFile, sequence, timestamp, dedupeKey) in records {
            guard session.agent == .copilot, fileID == sourceFile,
                  let identity = recordIdentity, identity.fileID == sourceFile else { continue }
            try db.cachedStatement(sql: """
                DELETE FROM events
                WHERE dedupe_key=? AND seq=? AND ts=? AND kind='unknown' AND text IS NULL
                    AND tool_name IS NULL AND meta_json='{"unrecognized":true}' AND blob_id IS NULL
                    AND session_id IN (
                        SELECT id FROM sessions WHERE agent='copilot' AND native_id=? AND file_id=?
                            AND record_device=? AND record_inode=? AND source_deleted_at IS NULL
                    )
                """).execute(arguments: [dedupeKey, sequence, timestamp, session.nativeID, sourceFile,
                                          identity.device, identity.inode])
        }
        for record in Self.coalescingSessionRuns(records) {
            switch record {
            case .session(let session):
                let identity = recordIdentity.flatMap { $0.fileID == session.fileID ? $0 : nil }
                try Self.save(redact ? IndexSecretRedaction.session(session) : session, recordIdentity: identity, db: db)
                if let fileID, session.fileID == fileID, session.key.agent == .claudeCode, session.referenceOnly != true {
                    admittedClaudeFiles.insert(session.key)
                }
            case .event(let event):
                if event.kind == .thinking {
                    guard includeThinking, event.session.agent == .claudeCode, let text = event.text,
                          text.utf8.count <= EventKind.maximumThinkingBytes,
                          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                }
                let stored = redact ? IndexSecretRedaction.event(event) : event
                try Self.save(stored, db: db)
                if let fileID, let location = stored.inheritedLocation, admittedClaudeFiles.contains(location.child) {
                    try Self.recordInheritedTranscript(stored, in: location, fileID: fileID, db: db)
                }
            case .tokens(let event):
                try Self.save(event, db: db)
                if db.changesCount != 0 {
                    if quote != nil { touchedUsage.insert(event.dedupeKey) }
                    if event.session.agent == .copilot, let order = event.sourceSequence {
                        let sessionID = try Self.sessionID(event.session, db: db)
                        if let model = event.model {
                            let key = CopilotAccounting.Key(sessionID: sessionID, model: model)
                            if try CopilotAccounting.coversCall(key, sequence: order, db: db) { copilotKeys.insert(key) }
                        }
                        if try event.model == nil || CopilotAccounting.hasModelLessCalls(sessionID: sessionID, db: db) {
                            copilotKeys.formUnion(try CopilotAccounting.snapshotKeys(sessionID: sessionID, db: db))
                        }
                    }
                }
            case .copilotUsageSnapshot(let sample):
                let sessionID = try Self.sessionID(sample.session, db: db)
                if let key = try CopilotAccounting.record(sample, sessionID: sessionID, db: db) {
                    copilotKeys.insert(key)
                }
                if try CopilotAccounting.hasModelLessCalls(sessionID: sessionID, db: db) {
                    // Reconcile on replay too: a stored snapshot can already
                    // exist with amounts calculated by an older parser.
                    copilotKeys.formUnion(try CopilotAccounting.snapshotKeys(sessionID: sessionID, db: db))
                }
            case let .removeEmptyPlaceholder(session, fileID, sequence, dedupeKey):
                try db.cachedStatement(sql: """
                    DELETE FROM events
                    WHERE dedupe_key=? AND seq=? AND kind='unknown' AND text=''
                        AND tool_name IS NULL AND meta_json IS NULL AND blob_id IS NULL
                        AND session_id IN (
                            SELECT id FROM sessions WHERE agent=? AND native_id=? AND file_id=?
                                AND source_deleted_at IS NULL
                        )
                    """).execute(arguments: [dedupeKey, sequence, session.agent.rawValue, session.nativeID, fileID])
            case .removeCopilotUsagePlaceholder: break // checked before updating the session owner
            case .rateLimit(let sample): try Self.save(sample, db: db)
            }
        }
        for (sessionID, keys) in Dictionary(grouping: copilotKeys, by: \.sessionID) {
            let covered = try CopilotAccounting.coveredCalls(sessionID: sessionID, db: db)
            for key in keys {
                try CopilotAccounting.reconcile(key, covered: covered[key] ?? [], touchedUsage: &touchedUsage, db: db)
            }
        }
        if let quote, !touchedUsage.isEmpty {
            var writer = try TokenQuoteStore.Writer(quote: quote, db: db)
            try writer.apply(to: touchedUsage, db: db)
        }
    }

    /// Full normalized transcript. Use transcriptPage for interactive reads.
    public func events(in session: SessionKey) throws -> [EventRecord] {
        try databasePool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT e.* FROM events e JOIN sessions s ON s.id=e.session_id
                WHERE s.agent=? AND s.native_id=? ORDER BY e.seq,e.id
                """, arguments: [session.agent.rawValue, session.nativeID]).map { row in
                try Self.readTranscriptEvent(row, in: session)
            }
        }
    }

    static func readTranscriptEvent(_ row: Row, in session: SessionKey) throws -> EventRecord {
        guard let kind = EventKind(rawValue: row["kind"]) else { throw StoreError.invalidStoredValue }
        let channel: String? = row["transcript_channel"]
        return EventRecord(session: session, sequence: row["seq"], timestamp: row["ts"], kind: kind,
                           toolName: row["tool_name"], text: row["text"], metadataJSON: row["meta_json"],
                           dedupeKey: row["dedupe_key"], transcriptChannel: channel.flatMap(TranscriptChannel.init(rawValue:)))
    }

    private static func sessionID(_ key: SessionKey, db: Database) throws -> Int64 {
        // Cached: the ingest writer resolves the owner of every event (NFR-3).
        guard let id = try Int64.fetchOne(db.cachedStatement(sql: "SELECT id FROM sessions WHERE agent=? AND native_id=?"),
                                          arguments: [key.agent.rawValue, key.nativeID]) else { throw StoreError.missingSession }
        return id
    }

    /// Every `.session` record is a full row upsert, and the Claude decoder emits
    /// one for almost every line. Fold each run of records for one session that
    /// `sharesRun` into the run's first slot. `merged(with:)` mirrors the upsert
    /// below, so the row ends the batch as if every record were saved in order.
    /// Records saved in between read only the row's id, file and archive state,
    /// which the run's first record already settles, and its project, which the
    /// upsert never writes.
    static func coalescingSessionRuns(_ records: [NormalizedRecord]) -> [NormalizedRecord] {
        var result: [NormalizedRecord] = []
        result.reserveCapacity(records.count)
        var runs: [StoredSessionKey: Int] = [:]
        for record in records {
            guard case .session(let session) = record else { result.append(record); continue }
            let stored = StoredSessionKey(session.key)
            if let slot = runs[stored], case .session(let first) = result[slot], first.sharesRun(with: session) {
                result[slot] = .session(first.merged(with: session))
            } else {
                runs[stored] = result.count
                result.append(record)
            }
        }
        return result
    }

    private static func save(_ value: SessionRecord, recordIdentity: RecordIdentity?, db: Database) throws {
        try db.cachedStatement(sql: """
            INSERT INTO sessions(agent,native_id,source_id,file_id,environment,cwd,title,started_at,last_event_at,status,
                git_branch,cli_version,model_primary,parent_native_id,entrypoint,model_provider,git_sha,context_window,context_used,context_model,
                record_device,record_inode)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(agent,native_id) DO UPDATE SET
            source_id=excluded.source_id,file_id=coalesce(excluded.file_id,sessions.file_id),environment=excluded.environment,
            source_deleted_at=CASE WHEN excluded.file_id IS NULL THEN sessions.source_deleted_at ELSE NULL END,
            cwd=coalesce(excluded.cwd,sessions.cwd),title=coalesce(excluded.title,sessions.title),
            started_at=min(coalesce(excluded.started_at,sessions.started_at),coalesce(sessions.started_at,excluded.started_at)),
            last_event_at=max(coalesce(excluded.last_event_at,sessions.last_event_at),coalesce(sessions.last_event_at,excluded.last_event_at)),
            status=CASE WHEN excluded.status='unknown' THEN sessions.status ELSE excluded.status END,
            git_branch=coalesce(excluded.git_branch,sessions.git_branch),cli_version=coalesce(excluded.cli_version,sessions.cli_version),
            model_primary=coalesce(excluded.model_primary,sessions.model_primary),
            parent_native_id=coalesce(excluded.parent_native_id,sessions.parent_native_id),
            entrypoint=coalesce(excluded.entrypoint,sessions.entrypoint),
            model_provider=coalesce(excluded.model_provider,sessions.model_provider),
            git_sha=coalesce(excluded.git_sha,sessions.git_sha),
            context_window=CASE WHEN excluded.context_used IS NULL THEN sessions.context_window ELSE excluded.context_window END,
            context_used=coalesce(excluded.context_used,sessions.context_used),
            context_model=CASE WHEN excluded.context_used IS NULL THEN sessions.context_model ELSE excluded.context_model END,
            record_device=CASE WHEN excluded.record_device IS NOT NULL THEN excluded.record_device
                WHEN sessions.source_id=excluded.source_id AND (excluded.file_id IS NULL OR sessions.file_id=excluded.file_id)
                    THEN sessions.record_device END,
            record_inode=CASE WHEN excluded.record_inode IS NOT NULL THEN excluded.record_inode
                WHEN sessions.source_id=excluded.source_id AND (excluded.file_id IS NULL OR sessions.file_id=excluded.file_id)
                    THEN sessions.record_inode END
            WHERE NOT ?
            """).execute(arguments: [value.key.agent.rawValue, value.key.nativeID, value.sourceID, value.fileID,
                                      value.environment, value.cwd, value.title, value.startedAt, value.lastEventAt, value.status.rawValue,
                                      value.gitBranch, value.cliVersion, value.model, value.parentNativeID,
                                      value.entrypoint, value.modelProvider, value.gitSHA, value.contextWindow, value.contextUsed,
                                      value.contextModel, recordIdentity?.device, recordIdentity?.inode, value.referenceOnly == true])
        // Resolve known children even if the parent is imported after them.
        if value.key.agent == .claudeCode || value.key.agent == .codex || value.parentNativeID != nil {
            try db.cachedStatement(sql: """
                UPDATE sessions AS child SET parent_session_id=(
                    SELECT parent.id FROM sessions AS parent
                    WHERE parent.agent=child.agent AND parent.native_id=child.parent_native_id
                        AND parent.id<>child.id
                )
                WHERE child.agent=? AND child.parent_native_id IS NOT NULL AND child.parent_session_id IS NULL
                    AND (child.native_id=? OR child.parent_native_id=?)
                """).execute(arguments: [value.key.agent.rawValue, value.key.nativeID, value.key.nativeID])
        }
    }

    private static func save(_ value: EventRecord, db: Database) throws {
        let session = try sessionID(value.session, db: db)
        if let channel = value.transcriptChannel {
            guard value.kind == .user || value.kind == .assistant,
                  value.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            else { throw StoreError.invalidTranscriptChannel }
            if channel == .fallback, try Bool.fetchOne(db.cachedStatement(sql: """
                SELECT EXISTS(SELECT 1 FROM events WHERE session_id=? AND transcript_channel='preferred')
                """), arguments: [session]) == true { return }
        }
        var blob: Int64?
        var origin: String?
        if value.kind == .toolResult, let capture = value.toolOutput {
            if let address = capture.origin { origin = String(decoding: try recordEncoder.encode(address), as: UTF8.self) }
            if let text = capture.archiveText, let encoded = try ToolOutputArchive.encode(text, limit: ToolOutputArchive.limit(db)) {
                try db.cachedStatement(sql: "INSERT INTO blobs(codec,raw_len,data) VALUES('lzfse',?,?)")
                    .execute(arguments: [encoded.rawCount, encoded.bytes])
                blob = db.lastInsertedRowID
            }
        }
        let inputOrigin: String?
        if value.kind == .toolCall, let address = value.toolInput?.origin {
            inputOrigin = String(decoding: try recordEncoder.encode(address), as: UTF8.self)
        } else { inputOrigin = nil }
        let toolAction = try encodedToolAction(value.toolAction)
        try db.cachedStatement(sql: """
            INSERT INTO events(session_id,seq,ts,kind,tool_name,text,meta_json,dedupe_key,transcript_channel,blob_id,
                               tool_output_origin,tool_input_origin,tool_action)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(dedupe_key) DO UPDATE SET session_id=excluded.session_id,seq=excluded.seq,ts=excluded.ts,
            kind=excluded.kind,tool_name=excluded.tool_name,text=excluded.text,meta_json=excluded.meta_json,
            transcript_channel=excluded.transcript_channel,blob_id=excluded.blob_id,tool_output_origin=excluded.tool_output_origin,
            tool_input_origin=excluded.tool_input_origin,tool_action=excluded.tool_action
            WHERE NOT ? AND ((events.session_id=excluded.session_id AND NOT ?)
                OR (events.session_id<>excluded.session_id AND ?))
            """).execute(arguments: [session, value.sequence, value.timestamp, value.kind.rawValue,
                                      value.toolName, value.text, value.metadataJSON, value.dedupeKey,
                                      value.transcriptChannel?.rawValue, blob, origin, inputOrigin, toolAction,
                                      value.session.agent == .copilot, value.recordedOwnership == .inherited,
                                      value.recordedOwnership != nil])
        let accepted = db.changesCount == 1
        let inheritedClaude = value.session.agent == .claudeCode && value.recordedOwnership == .inherited
            && value.dedupeKey.hasPrefix("claude:event:") && !value.dedupeKey.hasPrefix("claude:event:file:")
        if !accepted, value.session.agent == .copilot || inheritedClaude, let toolAction {
            // Backfill only the same producer event and preview. A Claude
            // resume copy need not have the original's physical file position;
            // keep the existing timestamp, order and owner.
            try db.cachedStatement(sql: """
                UPDATE events SET tool_action=?
                WHERE dedupe_key=? AND session_id=? AND (seq=? OR ?) AND kind=? AND text IS ?
                    AND tool_name IS ? AND meta_json IS ? AND tool_action IS NULL
                """).execute(arguments: [toolAction, value.dedupeKey, session, value.sequence, inheritedClaude,
                                          value.kind.rawValue, value.text, value.toolName, value.metadataJSON])
        }
        if value.transcriptChannel == .preferred && accepted {
            // FTS triggers remove the superseded copies in the same writer transaction.
            try db.cachedStatement(sql: "DELETE FROM events WHERE session_id=? AND transcript_channel='fallback'")
                .execute(arguments: [session])
        }
        if value.kind == .toolResult {
            // Copilot display rows are immutable. Attach a missing archive only
            // when this replay agrees with the indexed owner, sequence and preview.
            if !accepted, value.session.agent == .copilot, origin != nil || blob != nil {
                try db.cachedStatement(sql: """
                    UPDATE events SET blob_id=?,tool_output_origin=coalesce(tool_output_origin,?)
                    WHERE dedupe_key=? AND session_id=? AND seq=? AND kind='tool_result' AND text IS ?
                        AND blob_id IS NULL AND (tool_output_origin IS NULL OR
                            json_extract(tool_output_origin,'$.digest') IS json_extract(?,'$.digest'))
                    """).execute(arguments: [blob, origin, value.dedupeKey, session, value.sequence, value.text, origin])
            }
            try ToolOutputArchive.removeUnreferenced(blob, db: db)
            return
        }
        if value.kind == .toolCall, !accepted, value.session.agent == .copilot, let inputOrigin {
            // Existing Copilot display rows are immutable. Backfill only the
            // locator of the same event, owner, file position and preview.
            try db.cachedStatement(sql: """
                UPDATE events SET tool_input_origin=?
                WHERE dedupe_key=? AND session_id=? AND seq=? AND kind='tool_call' AND text IS ?
                    AND tool_name IS ? AND meta_json IS ? AND tool_input_origin IS NULL
                """).execute(arguments: [inputOrigin, value.dedupeKey, session, value.sequence,
                                          value.text, value.toolName, value.metadataJSON])
            return
        }
        // A same-owner Claude copy cannot replace an earlier event. It can
        // supply a missing message ID for the same producer record UUID.
        // The file/sequence fallback does not identify a stable producer record.
        guard !accepted, value.recordedOwnership == .inherited,
              value.session.agent == .claudeCode, value.kind == .assistant,
              !value.dedupeKey.hasPrefix("claude:event:file:"), let metadata = value.metadataJSON,
              let fields = try? recordDecoder.decode([String: String].self, from: Data(metadata.utf8)),
              let messageID = fields["claude_message_id"], !messageID.isEmpty else { return }
        try db.cachedStatement(sql: """
            UPDATE events SET meta_json=json_set(coalesce(meta_json,'{}'),'$.claude_message_id',?)
            WHERE dedupe_key=? AND session_id=? AND kind='assistant' AND CASE
                WHEN meta_json IS NULL THEN 1
                WHEN length(CAST(meta_json AS BLOB))<=4096 AND json_valid(meta_json)
                THEN json_type(meta_json)='object' AND json_type(meta_json,'$.claude_message_id') IS NULL
                ELSE 0 END
            """).execute(arguments: [messageID, value.dedupeKey, session])
    }

    // Shared by every event the writer saves instead of constructing a coder per record.
    private static let recordEncoder = JSONEncoder()
    private static let recordDecoder = JSONDecoder()
    private static let toolActionEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static func encodedToolAction(_ evidence: ToolActionEvidence?) throws -> String? {
        guard let evidence, !evidence.isEmpty else { return nil }
        return String(decoding: try toolActionEncoder.encode(evidence), as: UTF8.self)
    }

    private static func save(_ sample: RateLimitSnapshot, db: Database) throws {
        if let percent = sample.usedPercent, !percent.isFinite || percent < 0 { throw StoreError.invalidRateLimit }
        try db.cachedStatement(sql: """
            INSERT INTO rate_limit_snapshots(ts,agent,limit_id,window,window_minutes,used_percent,resets_at,plan_type)
            VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(agent,limit_id,window,ts) DO UPDATE SET
                window_minutes=excluded.window_minutes,used_percent=excluded.used_percent,
                resets_at=excluded.resets_at,plan_type=excluded.plan_type
            """).execute(arguments: [sample.timestamp, sample.agent.rawValue, sample.limitID, sample.window.rawValue,
                                      sample.windowMinutes, sample.usedPercent, sample.resetsAt, sample.planType])
    }

    private static func save(_ value: TokenEvent, db: Database) throws {
        let c = value.counts
        if let sequence = value.sourceSequence {
            guard value.session.agent == .copilot, value.precision == .call, sequence >= 0 else {
                throw StoreError.invalidTokenCounts
            }
        }
        let parts = [c.inputFresh, c.cacheRead, c.cacheWrite, c.cacheWrite1h, c.output]
        guard parts.allSatisfy({ $0 >= 0 }), c.reasoning >= 0 && c.reasoning <= c.output
        else { throw StoreError.invalidTokenCounts }
        var total: Int64 = 0
        for part in parts {
            let (next, overflow) = total.addingReportingOverflow(part)
            guard !overflow else { throw StoreError.invalidTokenCounts }
            total = next
        }
        guard let session = try Row.fetchOne(db.cachedStatement(sql: "SELECT id,project_id FROM sessions WHERE agent=? AND native_id=?"),
                                             arguments: [value.session.agent.rawValue, value.session.nativeID])
        else { throw StoreError.missingSession }
        let sessionID: Int64 = session["id"]
        let projectID: Int64? = session["project_id"]
        if value.session.agent == .claudeCode {
            // Replay can correct an owner recorded before sessionId was used.
            // Changing ownership alone must not replace compatible usage with
            // an older copy or introduce a second billable response.
            let compatible = """
                token_events.agent=excluded.agent AND token_events.precision=excluded.precision
                AND (token_events.model=excluded.model OR token_events.model IS NULL OR excluded.model IS NULL)
                AND token_events.input_fresh=excluded.input_fresh AND token_events.cache_read=excluded.cache_read
                AND token_events.cache_write=excluded.cache_write AND token_events.cache_write_1h=excluded.cache_write_1h
                AND token_events.reasoning=excluded.reasoning AND excluded.output>=token_events.output
                """
            let canSetOwner = value.recordedOwnership != nil
            try db.cachedStatement(sql: """
                INSERT INTO token_events(session_id,project_id,agent,model,ts,input_fresh,cache_read,cache_write,cache_write_1h,
                    output,reasoning,precision,dedupe_key)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(dedupe_key) DO UPDATE SET
                    session_id=CASE WHEN ? THEN excluded.session_id ELSE token_events.session_id END,
                    project_id=CASE WHEN ? THEN excluded.project_id ELSE token_events.project_id END,
                    output=CASE WHEN \(compatible) THEN excluded.output ELSE token_events.output END,
                    model=CASE WHEN \(compatible) THEN coalesce(token_events.model,excluded.model) ELSE token_events.model END
                WHERE (token_events.agent=excluded.agent AND token_events.session_id<>excluded.session_id AND ?)
                    OR (\(compatible))
                """).execute(arguments: [sessionID, projectID, value.session.agent.rawValue, value.model,
                                          value.timestamp, c.inputFresh, c.cacheRead, c.cacheWrite, c.cacheWrite1h,
                                          c.output, c.reasoning, value.precision.rawValue, value.dedupeKey,
                                          canSetOwner, canSetOwner, canSetOwner])
            return
        }
        try db.cachedStatement(sql: """
            INSERT INTO token_events(session_id,project_id,agent,model,ts,input_fresh,cache_read,cache_write,cache_write_1h,output,reasoning,precision,dedupe_key,source_seq)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(dedupe_key) DO UPDATE SET
            project_id=excluded.project_id,
            agent=excluded.agent,model=excluded.model,ts=excluded.ts,input_fresh=excluded.input_fresh,
            cache_read=excluded.cache_read,cache_write=excluded.cache_write,cache_write_1h=excluded.cache_write_1h,
            output=excluded.output,reasoning=excluded.reasoning,precision=excluded.precision
            WHERE token_events.session_id=excluded.session_id AND excluded.agent<>'copilot'
            """).execute(arguments: [sessionID, projectID, value.session.agent.rawValue, value.model, value.timestamp,
                              c.inputFresh, c.cacheRead, c.cacheWrite, c.cacheWrite1h, c.output, c.reasoning, value.precision.rawValue,
                              value.dedupeKey, value.sourceSequence])
    }

    @discardableResult
    private static func save(_ checkpoint: Checkpoint, fileID: Int64, db: Database,
                             replayWithoutDecoderState: Bool = false) throws -> Checkpoint {
        guard !checkpoint.sourceFileWasMissing, checkpoint.size >= 0, checkpoint.offset >= 0, checkpoint.offset <= checkpoint.size,
              checkpoint.parserVersion > 0, checkpoint.sequence >= -1, checkpoint.unknownRecords >= 0,
              (checkpoint.decoderState?.count ?? 0) <= Checkpoint.maximumDecoderStateBytes
        else { throw StoreError.invalidCheckpoint }
        var checkpoint = try IndexSecretRedaction.enabled(db) ? IndexSecretRedaction.checkpoint(checkpoint) : checkpoint
        if replayWithoutDecoderState {
            checkpoint.decoderState = nil
            checkpoint.parserVersion = 0
        }
        try db.execute(sql: """
            UPDATE source_files SET device=?,inode=?,size=?,mtime_ns=?,read_offset=?,parser_version=?,
                last_seq=?,previous_ts=?,decoder_state=?,unknown_records=?,
                state=CASE WHEN ? < ? THEN 'partial' ELSE 'ok' END,last_error=NULL,confirm_session_identity=0
            WHERE id=?
            """, arguments: [checkpoint.device, checkpoint.inode, checkpoint.size, checkpoint.modificationTimeNS,
                              checkpoint.offset, checkpoint.parserVersion, checkpoint.sequence,
                              checkpoint.previousTimestamp, checkpoint.decoderState, checkpoint.unknownRecords,
                              checkpoint.offset, checkpoint.size, fileID])
        guard db.changesCount == 1 else { throw StoreError.missingFile }
        return checkpoint
    }
}

/// The sessions table compares ids byte by byte. Swift's `String` equality and
/// hashing would also match canonically equivalent spellings, such as NFC and
/// NFD, which are two rows there.
private struct StoredSessionKey: Hashable {
    let agent: AgentKind
    let nativeID: [UInt8]

    init(_ key: SessionKey) {
        agent = key.agent
        nativeID = Array(key.nativeID.utf8)
    }
}

private extension SessionRecord {
    /// Folding must leave the same row and parent link as saving in order, so the
    /// fields the upsert replaces must agree. A parent link, once resolved, is never
    /// replaced, so the named parent must agree too. Saving a Claude or Codex row
    /// always resolves waiting links; for other agents only a row that names a
    /// parent does, so they keep each such record in place.
    func sharesRun(with other: SessionRecord) -> Bool {
        key.agent == other.key.agent && Self.sameBytes(key.nativeID, other.key.nativeID) &&
            sourceID == other.sourceID && fileID == other.fileID && Self.sameBytes(environment, other.environment) &&
            (referenceOnly == true) == (other.referenceOnly == true) &&
            Self.sameBytes(parentNativeID, other.parentNativeID) &&
            (parentNativeID == nil || key.agent == .claudeCode || key.agent == .codex)
    }

    /// Compare as SQLite does; see `StoredSessionKey`.
    static func sameBytes(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a.utf8.elementsEqual(b.utf8)
    }

    /// The row after saving `self` and then `later` with the sessions upsert.
    func merged(with later: SessionRecord) -> SessionRecord {
        // A reference-only record never updates an existing row; only the first can insert one.
        guard referenceOnly != true else { return self }
        var value = later
        value.cwd = later.cwd ?? cwd
        value.title = later.title ?? title
        value.startedAt = [startedAt, later.startedAt].compactMap { $0 }.min()
        value.lastEventAt = [lastEventAt, later.lastEventAt].compactMap { $0 }.max()
        if later.status == .unknown { value.status = status }
        value.gitBranch = later.gitBranch ?? gitBranch
        value.cliVersion = later.cliVersion ?? cliVersion
        value.model = later.model ?? model
        value.parentNativeID = later.parentNativeID ?? parentNativeID
        value.entrypoint = later.entrypoint ?? entrypoint
        value.modelProvider = later.modelProvider ?? modelProvider
        value.gitSHA = later.gitSHA ?? gitSHA
        // The context measurement moves only with a record that has one.
        if later.contextUsed == nil {
            value.contextWindow = contextWindow
            value.contextUsed = contextUsed
            value.contextModel = contextModel
        }
        return value
    }
}
