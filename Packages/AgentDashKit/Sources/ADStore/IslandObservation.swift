import ADCore
import Foundation
import GRDB
import Synchronization

public struct IslandPromptReference: Equatable, Sendable {
    public let sequence, eventID: Int64
    public let key: String

    public init(sequence: Int64, eventID: Int64, key: String) {
        self.sequence = sequence; self.eventID = eventID; self.key = key
    }

    public func follows(_ previous: Self) -> Bool {
        key != previous.key && (sequence,eventID) > (previous.sequence,previous.eventID)
    }
}

/// Index projection only. Observe has no terminal identity, pending permissions or answers.
public struct IndexedIslandSession: Identifiable, Equatable, Sendable {
    public let id: SessionKey
    public let status: SessionStatus
    public let title, project, prompt, tool, toolTarget, lastReply: String?
    public let started, activity, promptTime: Int64?
    public let promptReference: IslandPromptReference?
    public let statusConfirmed: Bool
    public let turnEnded: Bool
    /// The index already has the CLI's own end-of-turn record; the status
    /// stays running only until the silence window confirms it (SPEC §10).
    public let turnFinished: Bool
    /// When `turnFinished`, the time of that end-of-turn record. Bookkeeping
    /// lines without a status signal move `activity`, not this.
    public let turnFinishedAt: Int64?

    public init(id: SessionKey, status: SessionStatus, title: String?, project: String?,
                prompt: String?, tool: String?, lastReply: String?, started: Int64?, activity: Int64?,
                promptTime: Int64? = nil, turnEnded: Bool = false, toolTarget: String? = nil,
                promptReference: IslandPromptReference? = nil, statusConfirmed: Bool = true, turnFinished: Bool = false,
                turnFinishedAt: Int64? = nil) {
        self.id = id; self.status = status; self.title = title; self.project = project
        self.prompt = prompt; self.tool = tool; self.toolTarget = toolTarget; self.lastReply = lastReply
        self.started = started; self.activity = activity; self.promptTime = promptTime; self.turnEnded = turnEnded
        self.promptReference = promptReference; self.statusConfirmed = statusConfirmed
        self.turnFinished = turnFinished; self.turnFinishedAt = turnFinished ? turnFinishedAt : nil
    }

    fileprivate init?(_ row: Row) {
        guard let agent = AgentKind(rawValue: row["agent"]), let status = SessionStatus(rawValue: row["status"]) else { return nil }
        id = SessionKey(agent: agent, nativeID: row["native_id"])
        self.status = status; title = row["title"]; project = row["project"]; prompt = row["prompt"]
        tool = row["tool"]; toolTarget = row["target"]
        promptTime = row["prompt_time"]
        if let eventID: Int64 = row["prompt_event_id"], let sequence: Int64 = row["prompt_seq"],
           let key: String = row["prompt_key"] {
            promptReference = .init(sequence:sequence,eventID:eventID,key:key)
        } else { promptReference = nil }
        statusConfirmed = !(row["status_dirty"] as Bool)
        turnEnded = statusConfirmed && (row["status_reason"] as String?) == "waitingForReply"
        turnFinished = statusConfirmed && status == .running && (row["activity_action"] as String?) == "turnFinished"
        turnFinishedAt = turnFinished ? row["activity_last_event_at"] : nil
        lastReply = row["reply"]; started = row["started_at"]; activity = row["last_event_at"]
    }
}

public struct IslandIndexSnapshot: Equatable, Sendable {
    public let rows: [IndexedIslandSession]
    /// Permission verdict for the connected keys in this database snapshot.
    /// A withheld key does not expose a path, title, or reason.
    public let eligibleConnections: Set<SessionKey>
    public let withheldConnections: Set<SessionKey>

    package init(rows: [IndexedIslandSession], eligibleConnections: Set<SessionKey>, withheldConnections: Set<SessionKey> = []) {
        self.rows = rows
        self.eligibleConnections = eligibleConnections
        self.withheldConnections = withheldConnections
    }
}

public extension AgentStore {
    /// Running and waiting rows match the menu's source/archive filters, without its six-row
    /// preview limit. Terminal rows only track transitions after subscription; historical
    /// completions must not wake the island at launch. No raw source files or usage ledger.
    func islandUpdates(including connected: Set<SessionKey> = []) -> some AsyncSequence<IslandIndexSnapshot, any Error> & Sendable {
        // Retain IDs, never past content. When a live row disappears, inspect its actual
        // terminal state in the same snapshot even if its last event is hours old. A
        // bounded tail keeps a hovered banner responsive to exclusions and deletion.
        let tracked = Mutex<[Int64]>([])
        let connectionData = (try? JSONEncoder().encode(Array(connected))) ?? Data("[]".utf8)
        let attached = String(decoding: connectionData, as: UTF8.self)
        let digests = Dictionary(grouping:connected,by:ArchiveRetentionStore.digest)
        let checks = Array(digests.keys).sorted { $0.lexicographicallyPrecedes($1) }
        return ValueObservation.tracking { db in
            let previous = tracked.withLock { $0.map(String.init).joined(separator:",") }
            var withheld = Set<SessionKey>()
            for offset in stride(from:0,to:checks.count,by:256) {
                let batch = checks[offset..<min(offset+256,checks.count)]
                let marks = Array(repeating:"?",count:batch.count).joined(separator:",")
                let denied = try Data.fetchAll(db,sql:"SELECT digest FROM session_exclusion_keys WHERE digest IN (\(marks))",
                                               arguments:StatementArguments(batch))
                for digest in denied { withheld.formUnion(digests[digest] ?? []) }
            }
            let result = try Row.fetchAll(db, sql: """
                SELECT s.id,s.agent,s.native_id,s.status,s.status_reason,s.status_dirty,s.activity_action,s.activity_last_event_at,
                       s.display_title AS title,
                       coalesce(p.display_name,s.cwd) AS project,s.started_at,s.last_event_at,
                       CASE WHEN length(CAST(u.text AS BLOB))<=16384 THEN u.text END AS prompt,u.ts AS prompt_time,
                       u.id AS prompt_event_id,u.seq AS prompt_seq,u.dedupe_key AS prompt_key,
                       CASE WHEN s.status='running' AND s.status_dirty=0 AND length(CAST(e.tool_name AS BLOB))<=512
                            THEN e.tool_name END AS tool,
                       CASE WHEN length(CAST(e.tool_action AS BLOB))<=16384 AND json_valid(e.tool_action) THEN
                            coalesce(json_extract(e.tool_action,'$.files[0].path'),json_extract(e.tool_action,'$.command')) END AS target,
                       CASE WHEN s.status_dirty=0 AND (s.status IN ('failed','completed') OR s.status_reason='waitingForReply'
                                                      OR (s.status='running' AND s.activity_action='turnFinished')) THEN
                         (SELECT CASE WHEN length(CAST(text AS BLOB))<=16384 THEN text END
                          FROM events WHERE session_id=s.id AND (u.id IS NULL OR (seq,id)>(u.seq,u.id))
                            AND CASE WHEN s.status='failed' THEN
                                kind='error' OR (s.status_reason='toolResultError' AND kind='tool_result'
                                    AND CASE WHEN length(CAST(meta_json AS BLOB))<=8192 AND json_valid(meta_json) THEN
                                        json_type(meta_json,'$.success')='false' OR json_type(meta_json,'$.is_error')='true'
                                        OR (json_type(meta_json,'$.exit_code')='integer' AND json_extract(meta_json,'$.exit_code')<>0)
                                    END)
                                ELSE kind='assistant' END
                          ORDER BY seq DESC,id DESC LIMIT 1) END AS reply
                FROM titled_sessions s LEFT JOIN projects p ON p.id=s.project_id
                LEFT JOIN source_files f ON f.id=s.file_id
                LEFT JOIN events u ON u.id=(SELECT id FROM events WHERE session_id=s.id AND kind='user' ORDER BY seq DESC,id DESC LIMIT 1)
                LEFT JOIN events e ON e.id=s.activity_call_event_id AND e.session_id=s.id AND e.kind='tool_call'
                WHERE s.source_deleted_at IS NULL AND f.role IS NOT 'prompt_history'
                  AND s.id IN (SELECT id FROM sessions WHERE status IN ('running','waiting')
                               UNION ALL SELECT value FROM json_each(?)
                               UNION ALL SELECT c.id FROM json_each(?) j JOIN sessions c
                                 ON c.agent=json_extract(j.value,'$.agent') AND c.native_id=json_extract(j.value,'$.nativeID'))
                ORDER BY (s.status='running') DESC, s.last_event_at DESC, s.id DESC
                """, arguments: ["[" + previous + "]", attached])
            let live = result.filter { ["running","waiting"].contains($0["status"] as String) }
            let terminal = result.filter { ["failed","completed"].contains($0["status"] as String) }
            tracked.withLock { $0 = live.map { $0["id"] } + terminal.prefix(10).map { $0["id"] } }
            return IslandIndexSnapshot(rows:result.compactMap(IndexedIslandSession.init),
                                       eligibleConnections:connected.subtracting(withheld),withheldConnections:withheld)
        }.removeDuplicates().values(in: databasePool, bufferingPolicy: .bufferingNewest(1))
    }
}

public struct IslandTurnReadout: Equatable, Sendable {
    public let elapsed: Int64
    public let tokens, estimatedMicroUSD, editedFiles, addedLines, removedLines: Int64?
}

public extension AgentStore {
    /// Only on a visible terminal banner. Values are explicitly scoped to the last
    /// indexed prompt, not cumulative session rollups. Coarse usage cannot establish
    /// turn totals. File evidence describes recorded operations, not the user's disk.
    func islandTurnReadout(_ key: SessionKey, from start: Int64, through end: Int64,
                           promptEventID: Int64? = nil) throws -> IslandTurnReadout? {
        let span = end.subtractingReportingOverflow(start)
        guard start > 0, !span.overflow, span.partialValue >= 0 else { return nil }
        return try databasePool.read { db in
            guard let prompt = try Row.fetchOne(db, sql: """
                SELECT s.id AS session_id,u.seq AS prompt_seq,u.id AS prompt_id
                FROM sessions s JOIN events u ON u.id=(SELECT id FROM events
                    WHERE session_id=s.id AND kind='user' ORDER BY seq DESC,id DESC LIMIT 1)
                WHERE s.agent=? AND s.native_id=? AND s.source_deleted_at IS NULL
                AND s.last_event_at=? AND (s.status IN ('completed','failed') OR s.status_reason='waitingForReply'
                     OR (s.status='running' AND s.status_dirty=0 AND s.activity_action='turnFinished'))
                AND u.ts=? AND (? IS NULL OR (u.id=? AND s.status_dirty=0))
                """, arguments:[key.agent.rawValue,key.nativeID,end,start,promptEventID,promptEventID]) else { return nil }
            let id: Int64 = prompt["session_id"], seq: Int64 = prompt["prompt_seq"], eventID: Int64 = prompt["prompt_id"]
            // The call ledger has no shared event id. Only its recorded source
            // sequence can separate calls that collide with the prompt timestamp.
            // A same-sequence or unordered boundary call makes the total unknown.
            let usage = try Row.fetchOne(db,sql:"""
                WITH candidates AS (
                  SELECT *, CASE WHEN source_seq IS NULL THEN ts>? ELSE source_seq>? END AS attributable
                  FROM token_events WHERE session_id=? AND ts<=?
                    AND (source_seq>=? OR (source_seq IS NULL AND ts>=?))
                )
                SELECT CASE WHEN min(attributable AND precision='call') THEN
                    sum(input_fresh+cache_read+cache_write+cache_write_1h+output) END AS tokens,
                       CASE WHEN min(attributable AND precision='call' AND price_status IN ('priced','approx')) THEN
                    sum(cost_micro_usd) END AS cost
                FROM candidates
                """,arguments:[start,seq,id,end,seq,start])
            let edits = try Row.fetchOne(db,sql:"""
                SELECT nullif(count(DISTINCT path),0) AS files,
                       CASE WHEN count(added)=count(*) THEN sum(added) END AS added,
                       CASE WHEN count(removed)=count(*) THEN sum(removed) END AS removed
                FROM action_file_events f JOIN events e ON e.id=f.event_id AND e.session_id=f.session_id
                WHERE f.session_id=? AND f.ts<=? AND f.op IN ('edit','write','delete')
                  AND (e.seq,e.id)>(?,?)
                """,arguments:[id,end,seq,eventID])
            let tokens: Int64? = usage?["tokens"]
            let cost: Int64? = usage?["cost"]
            let files: Int64? = edits?["files"]
            let added: Int64? = edits?["added"]
            let removed: Int64? = edits?["removed"]
            return IslandTurnReadout(elapsed:span.partialValue/1000,tokens:tokens,estimatedMicroUSD:cost,
                                     editedFiles:files,addedLines:added,removedLines:removed)
        }
    }
}
