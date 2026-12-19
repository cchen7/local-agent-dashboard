# Agent Dashboard — Development Specification (for coding agents)

| Item | Value |
|---|---|
| Version | 1.2 (2026-12-04; adds the accepted FR-001 v0.3 requirements for M6; see §17 and §19). For shipped behavior see the [0.2.x release scope](RELEASE-SCOPE.md). |
| Product owner | Xin Chen |
| Platform | macOS 27 only, Apple silicon (arm64) only |
| Design | Agent Dashboard macOS prototype (maintainer-shared Figma file; see §11) |
| One-liner | A fully local, zero-network, read-only native macOS app that collects every local coding agent's sessions and token usage, gives one place to search and read them, draws a live token-usage chart, and estimates cost from vendor list prices. |

---

## 0. How to use this document (read first)

1. **This document is the single source of truth.** The Figma prototype defines look and layout only. If they disagree, this document wins. §18 lists where the prototype must be adjusted.
2. **MUST / MUST NOT / SHOULD / MAY** follow RFC 2119.
3. Every requirement has an ID (`SEC-`, `FR-`, `NFR-`, `ADP-`, `EXP-`). Reference IDs in commit messages, test names and PR descriptions.
4. **The hard constraints in §2 are never negotiable.** When in doubt, choose the option with fewer permissions, fewer dependencies and read-only behavior.
5. If something is not covered here, make the most conservative decision, record it in `docs/DECISIONS.md` (one short paragraph with the reason) and keep going. Do not stop and wait.
6. Do not add features that are not specified. In particular, never add AI/LLM capabilities (SEC-6).
7. **The agents' on-disk formats are undocumented and change between versions.** §5 was compiled from public sources in November 2026. **Before implementing each adapter, verify it against real files on the developer machine** (fixture capture, §15.2). When reality differs, real files win; update this document, `docs/FORMATS.md` and the tests.
8. Run the acceptance checklist in §15 before closing each milestone (§16).

---

## 1. Product overview

### 1.1 User and pain points

The user runs several coding agents side by side — Claude Code, Codex (CLI and desktop app), GitHub Copilot CLI and Grok Build. Sessions are numerous and scattered across directories and each agent's own storage; some agents also run in separate environments. Pain points:

- **Can't find things:** which agent and which session discussed X?
- **Can't see the state:** for each session — **which directory**, **what it is about**, **what the latest progress is**.
- **Can't control usage:** how fast tokens are burning right now, how much was used today/this week/this month, what that costs, which agent and which project use the most.

### 1.2 Goals (v1)

These are product goals. The [0.2.x release scope](RELEASE-SCOPE.md)
includes Claude Code, Codex and GitHub Copilot CLI. Grok Build support
remains a goal for a later release, after format capture and validation.

- G1 Auto-discover each agent's local sessions and usage data; index incrementally and in near real time.
- G2 **Unified full-text search** across agents, directories and environments; must work well for both Chinese and English.
- G3 **Read-only** session view: directory, branch, environment, main topics, latest progress, full transcript.
- G4 Per-project (directory) aggregation: "what have all agents done in this project lately?"
- G5 Live token-throughput chart (car-dyno style) with multiple periods; peak, total (cache included), cache hit rate, share, and comparison with the previous period.
- G6 A compact menu bar panel.
- G7 Cost estimates from vendor API list prices; the price table is a static file that an agent can update periodically (§8.4–8.5).

### 1.3 Non-goals (v1)

- Any network feature: auto-update, crash reporting, analytics, fetching prices or exchange rates.
- Any AI feature (summaries, Q&A, semantic or vector search).
- Telemetry (OpenTelemetry etc.): not received, not parsed. M6 adds only user-installed, local file-based island hooks (§19); Observe still reads the existing index.
- The App never modifies, deletes or moves agent files, or launches/resumes agents (only "Copy Resume Command"). Only the M6 hooks installer may edit its own hook entries (§19.2): run by the user as `adb-hooks`, or in-process in the App after a confirmed Settings action (DEV-161).
- Saving or sharing session transcripts from the dashboard.
- Cloud sessions (Copilot cloud agent, Codex cloud, anything running remotely).
- Reconciling with real bills: cost is an estimate from API list prices; subscription spend differs.
- Gemini CLI / Antigravity and Cursor (the user does not use them).
- Older macOS versions, Intel Macs, Mac App Store distribution.

---

## 2. Hard constraints (MUST, never broken)

| ID | Constraint | How it is enforced |
|---|---|---|
| SEC-1 | **Zero network.** The app never opens or accepts a network connection, including localhost. | App Sandbox ON; entitlements MUST NOT contain `com.apple.security.network.client` or `com.apple.security.network.server`. Without them the kernel denies network access. Checked in CI (§14.4). |
| SEC-2 | No networking APIs in code. | CI grep forbids: `URLSession`, `NSURLConnection`, `import Network`, `NWConnection`, `NWListener`, `CFSocket`, `CFStream`, `socket(`, `getaddrinfo`, `WKWebView`, `SFSafariViewController`. |
| SEC-3 | All agent sources remain **read-only** for the App and event bridge. The only M6 exception is the hooks installer, for the listed personal hook entries and their backups (§19). | Open sources read-only; snapshot external SQLite (§6.6); no source locks or timestamp changes. The installer runs as the user-run `adb-hooks`, or in-process in the App only from a confirmed Settings action, with user-selected grants for `~/.claude`, `~/.copilot`, `~/.codex` and `~/.agent-dashboard` (DEV-161); never automatically or as a child process. |
| SEC-4 | No third-party SDKs. Dependency allow-list: GRDB.swift (pinned). A zstd decoder (BSD, vendored as source) is allowed **only if** `.jsonl.zst` files actually exist on the machine. | `Package.resolved` committed; CI checks the dependency list. |
| SEC-5 | No child processes in the App or either island helper. No Apple Events except the M6 App's opt-in precise terminal jump (§12.1, D-I4). | Default to local app activation; require Automation consent for the specific allow-listed terminal. Denial, missing support or error falls back to app activation. If macOS declines that activation or does not confirm it, Jump may open the running app through NSWorkspace like a Dock click; the App sends no Apple event itself, and LaunchServices sends the reopen event as part of the open (DEV-162). Never send commands or keystrokes. |
| SEC-6 | No embedded AI: no model calls of any kind, including the on-device Foundation Models framework and NaturalLanguage embeddings/classifiers. "Main topics" and "latest progress" use deterministic rules (§10). | Code review; CI grep for `FoundationModels`, `NLEmbedding`, `CoreML`, `CreateML`. |
| SEC-7 | Keep the index and archived transcripts in the App's sandbox container. Only M6 Connected/Respond exchange minimal, masked, short-lived records in the user's private island spool (§19); never a transcript. | No Spotlight indexing, cloud storage or other shared locations. |
| SEC-8 | No session content in logs. | `os.Logger` only; every content interpolation uses `privacy: .private`; no custom log files. |
| SEC-9 | The island never grants a request automatically. Respond is opt-in per agent and client. With no explicit answer, the tool must not execute and the agent must show its own prompt. | Prove this for each supported version in EXP-I2 and the §19 failure cases before enabling a blocking hook. Otherwise show a reminder only. Hide the island from screen capture/sharing by default (ISL-6); verify by recording. |

---

## 3. Platform and stack

| Item | Decision |
|---|---|
| Deployment target | macOS 27.0; `ARCHS = arm64`. **No `#available` checks or back-compat branches.** |
| Toolchain | Swift 6.x bundled with Xcode 27; Swift 6 language mode, `StrictConcurrency = complete`. |
| UI | SwiftUI first (`NavigationSplitView`, `MenuBarExtra` with `.window` style, `Settings` scene, `.searchable(text:tokens:)`). Wrap `NSTableView` via `NSViewRepresentable` if very long transcripts need it. |
| Charts | Swift Charts (`LineMark`, `AreaMark`, `BarMark`, `RuleMark`, `PointMark`, `.interpolationMethod(.monotone)`). |
| Storage | SQLite (WAL) via GRDB.swift; FTS5 with a custom tokenizer (§9.2). |
| File watching | FSEvents (`FSEventStreamCreate`, `kFSEventStreamCreateFlagFileEvents`, latency 0.3–0.5 s). |
| Compression | Apple `Compression` (LZFSE) for archived large tool outputs. |
| Launch at login | `SMAppService.mainApp`. |
| Tests | Swift Testing (unit) + XCTest (performance, UI smoke). |
| Distribution | Developer ID signing + Hardened Runtime + notarization (notarization is uploaded from the developer machine; the app itself never connects). Personal use, not on the App Store. |

---

## 4. Architecture

### 4.1 Layers

```
┌──────────────────────────── App (SwiftUI) ────────────────────────────┐
│ MainWindow: Sessions / Projects / Token Usage   MenuBarPanel   Settings │
│ Onboarding                         ViewModels (@Observable, @MainActor) │
└───────────────▲───────────────────────────────────────▲───────────────┘
                │ ValueObservation (GRDB)                │ queries
┌───────────────┴──────────────┐   ┌────────────────────┴───────────────┐
│ Insights (title, topics,      │   │ Search (query parser → FTS5 SQL,    │
│ latest progress, status,      │   │ ranking, grouping by session,       │
│ files & commands)             │   │ snippets & highlights)              │
└───────────────▲──────────────┘   └────────────────────▲───────────────┘
                │                                       │
┌───────────────┴───────────────────────────────────────┴───────────────┐
│ Store (GRDB DatabasePool, migrations, FTS5, rollups, archive, pricing) │
└───────────────▲───────────────────────────────────────────────────────┘
                │ normalized records (idempotent upserts)
┌───────────────┴───────────────────────────────────────────────────────┐
│ Ingest (sources, FSEvents, incremental tailer, checkpoints, dedupe)    │
└───────────────▲───────────────────────────────────────────────────────┘
                │ one adapter per agent
┌───────────────┴───────────────────────────────────────────────────────┐
│ Adapters: ClaudeCode | Codex | Copilot | GrokBuild | (more later)      │
└───────────────────────────────────────────────────────────────────────┘
```

### 4.2 Modules (local Swift package `AgentDashKit`)

| Module | Responsibility | Depends on |
|---|---|---|
| `ADCore` | Domain models (`Source`, `Session`, `Event`, `TokenEvent`, `AgentKind`, `SessionStatus`, …), time and path utilities | — |
| `ADAdapters` | Discovery rules and parsers per agent; emit normalized records | ADCore |
| `ADStore` | Database, migrations, writes, queries, rollups, archive | ADCore, ADPrivacy, GRDB |
| `ADIngest` | Source lifecycle, FSEvents, tailer, checkpoints, scheduling | ADCore, ADAdapters, ADStore |
| `ADSearch` | Grouped search and masked, highlighted snippets | ADCore, ADStore, ADPrivacy |
| `ADInsights` | Titles, keywords, latest progress, status inference | ADCore, ADStore |
| `ADPrivacy` | Secret-masking rules, excluded paths | ADCore |
| `ADPricing` | Price table loading and validation, model matching, cost calculation (shared by the app and `Tools/pricing`) | ADCore |
| `ADIsland` (M6, planned) | Island state, request queue and views; combines indexed state with optional local hook events | ADBridgeKit, existing index/insight interfaces |
| `ADBridgeKit` (M6, planned) | File protocol and masking before anything leaves the process | Foundation; no external packages |
| `ADHooksKit` (M6) | Hooks installer: plan, preview, apply, receipts, backups, stable links and status | ADBridgeKit |

The app target depends only on `AgentDashKit` and never touches SQL directly.
In M6, the signed helper `adb-hook` (called by the agent) uses only Foundation
and ADBridgeKit; `adb-hooks` (run by the user) also uses ADHooksKit. The App
launches neither; it links ADHooksKit for the confirmed Settings action (DEV-161).

### 4.3 Concurrency

- `IngestCoordinator` is an `actor` that owns all sources and tailers. Parsing runs in background tasks: serial per file, parallel across files (concurrency = number of performance cores).
- All writes go through GRDB `DatabasePool`'s single writer, batched (≤ 500 records or ≤ 200 ms per transaction).
- The UI subscribes with `ValueObservation`; view models are `@MainActor @Observable`.
- Closing the window leaves the app running in the menu bar; ingestion continues.

---

## 5. Data sources and adapters

### 5.1 The Source model (handles "agents with their own environments")

A **Source** = one agent kind + one root directory + one environment label. An agent kind can have several sources.

```swift
struct Source {
  var id: Int64
  var agent: AgentKind                    // .claudeCode / .codex / .copilot / .grokBuild / ...
  var label: String                       // display name, e.g. "Claude Code", "Codex · work"
  var rootURL: URL                        // e.g. ~/.claude
  var environment: String                 // "Local", "Docker: devbox", "VM: ubuntu", "Synced from MacBook", ...
  var pathMappings: [PathMapping]         // in-environment path → host path, e.g. /workspace → ~/code
  var environmentRules: [EnvironmentRule] // tag sessions inside one root by record fields (EXP-1)
  var access: AccessKind                  // .defaultLocation (sandbox exception) / .bookmark(Data)
  var enabled: Bool
}
struct PathMapping { var from: String; var to: String }   // longest prefix wins
struct EnvironmentRule { var field: String; var equals: String; var environment: String }
// e.g. field "model_provider", equals "azure", environment "Work"
```

Scenarios covered (FR-SRC-1):

1. **Default locations:** `~/.claude`, `~/.codex`, `~/.copilot`, `~/.grok` are discovered automatically.
2. **Custom config directories:** the user set `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `COPILOT_HOME`, `GROK_HOME`, etc. A sandboxed app cannot read the user's shell environment, so the user adds that directory in Settings.
3. **Containers / VMs / dev containers:** if the agent's data directory is mounted or synced onto the host (bind mount, shared folder, sync folder), the user adds it as a Source with an environment label and path mappings. A container `cwd` such as `/workspace/api` is shown as the mapped host path.
4. **Desktop apps / other entry points:** Codex desktop app and Copilot App share the CLI's directory. The record's origin field (Codex `originator`, Copilot `producer`) distinguishes them; the UI shows them as entry points of the same agent.
5. **Data not on this Mac** (remote servers, cloud sandboxes): not supported in v1 (no network). The user may sync the directory locally and use scenario 3.
6. **Several environments mixed in one directory:** e.g. several Codex profiles sharing `~/.codex`. `environmentRules` tag sessions by record fields (such as `model_provider` or `originator`); rules are editable in Settings.
   Sources settings can edit path mappings and Codex rules for model provider and originator. Saving configuration preserves source permissions and does not rebuild indexed sessions.

#### 5.1.1 Exploration task EXP-1: Codex profiles sharing a root (developer investigation)

Background: Codex profiles may share one history root or store sessions separately. Codex supports several ways to separate environments:

- A different `CODEX_HOME`: separate login, config and session history.
- Profiles inside one `CODEX_HOME`: `~/.codex/<name>.config.toml`, selected with `--profile`; sessions go to the same `sessions/` folder.
- The desktop app and the CLI share `~/.codex`; records differ by `originator`.

Steps (in a terminal on the developer machine, not inside the app):

1. Find all possible Codex roots: `ls -d ~/.codex*`; search `~/.zshrc`, `~/.zprofile`, `~/.bashrc` etc. for `CODEX_HOME` and for aliases containing `codex`; run `find ~ -maxdepth 5 -type f -name 'rollout-*.jsonl' -not -path '*/.codex/*'` to find sessions outside the default root.
2. List profiles: `ls ~/.codex/*.config.toml`, plus `model_provider` and `[model_providers.*]` in `config.toml`.
3. Tabulate the distinguishing fields across all rollouts: combinations and counts of `session_meta` `originator`, `source`, `model_provider`, `cli_version`; distribution of `turn_context.model`.
4. Implement according to the result:
   - A second root exists → add it as a second Source; confirm the environment label with the user.
   - One root, but fields distinguish the environments → generate default `environmentRules` from the findings.
   - Records cannot be told apart → document it in `docs/FORMATS.md` and let the user assign environments by `cwd` prefix.
5. Write the findings to the "Codex environments" section of `docs/FORMATS.md`. Attach the table to the PR (**field values and counts only — never session content**).

### 5.2 Discovery and access (FR-SRC-2)

- Default locations are read through the read-only entitlement `com.apple.security.temporary-exception.files.home-relative-path.read-only` (§12.1).
- Other directories are picked with `NSOpenPanel` (`canChooseDirectories = true`, `showsHiddenFiles = true`) and stored as security-scoped bookmarks. Bookmarks are resolved at launch; a stale bookmark is flagged red in Settings with a "Grant access again" action.
- Adding a custom directory saves the agent type, source name, environment label, and read-only bookmark. Registration checks the authorized directory identity so alternate spellings do not duplicate an existing source for the same agent. It does not open session files or start indexing. Use Grant access again to refresh an existing source's permission.
- If a different directory occupies a registered pathname, adding it reports a path conflict (including equivalent path spellings) and preserves the original source and its history.
- Grant access again matches the same physical directory as Add Source. If the original moved, update its path and bookmark on the same source ID; choosing a replacement keeps the existing access and history. Selecting another spelling of the same directory preserves its saved path. Older bookmark sources without an identity need a live match from their existing bookmark. A default source's first bookmark may be granted for its configured path.
- The first-run onboarding (§11.7) lists the detected locations and their session-file counts.
- Removing a source stops its worker and forgets the stored bookmark without deleting indexed sessions or original files. Default discovery does not re-add it. Explicitly choosing the same directory path again restores the existing registration and checkpoint with a fresh read-only grant.

### 5.3 General parsing rules (all adapters)

| ID | Rule |
|---|---|
| ADP-1 | **Tolerant:** unknown record types, missing fields and malformed lines never crash or stop ingestion. Unknown records are stored as `kind = unknown` (raw JSON truncated to 2 KB) and counted in the Settings → Sources health panel. |
| ADP-2 | **Incremental:** for append-only JSONL, remember `(inode, size, offset)` per file and read only new bytes. Do not consume a final line without a trailing newline yet. If the file shrinks or the inode changes, treat it as rewritten and re-parse from the start (dedupe keys keep it idempotent). |
| ADP-3 | **Idempotent:** every normalized record has a deterministic `dedupe_key`; writes use `INSERT … ON CONFLICT DO NOTHING/UPDATE`. Parsing the same file twice yields identical results. |
| ADP-4 | **Parser versions:** each adapter has `parserVersion`. When it changes, files that still exist are re-parsed automatically. |
| ADP-5 | **Time:** store UTC epoch milliseconds as integers. Records without a timestamp inherit the previous record's. Transcript order follows file order (`seq`); statistics use timestamps. |
| ADP-6 | **Performance:** skip large useless records with a substring check before JSON decoding (e.g. Claude `file-history-snapshot`). Decode only the fields you need; ignore the rest. |
| ADP-7 | **Truncation:** searchable text keeps at most 2 KB per tool output across all text blocks. An oversized line with a successfully recovered result does not count as unknown. Replay replaces an obsolete empty marker for that same indexed record in the write transaction. Complete results that fit the configurable LZFSE archive limit (64 KiB by default) are stored separately from search. Storage can retain 64/32/16 KiB compressed or preview only. Larger results can be read on demand from a verified original record when available; displayed source reads are bounded and labeled if truncated. |

### 5.4 Adapter: Claude Code (ADP-CC)

| Item | Details |
|---|---|
| Root | `~/.claude` (user may add other roots, e.g. a custom `CLAUDE_CONFIG_DIR`) |
| Session files | `projects/<encoded-path>/<session-uuid>.jsonl` — one file per session, append-only |
| Subagents | Newer versions: `projects/<…>/<session-uuid>/subagents/agent-*.jsonl` with `agent-*.meta.json` (`agentType`, `description`). Older versions: `projects/<…>/agent-*.jsonl`. Index both separately and link `parent_session_id` when the parent ID is known. |
| Large tool outputs | `projects/<…>/<session-uuid>/tool-results/*.txt`: not indexed; read on demand when viewing. |
| Prompt history | `~/.claude/history.jsonl`: one line per prompt the user typed (timestamp + project path). Index as "prompt history" records so prompts stay searchable after transcripts are cleaned up. |
| Directory | **Never derive the path from the folder name** (`/` and `.` both become `-`; it cannot be reversed). Use each record's `cwd`; same for `gitBranch` and `version` (take the latest non-null value; `cwd` can change mid-session — record the change). |
| Record types | `user`: string `message.content` is a typed prompt (but `isMeta = true` means injected context, not user input); array content holds `tool_result` blocks (`is_error` = failure). `assistant`: `message.content` has `text` / `thinking` / `tool_use`; plus `message.usage`, `message.model`, `message.id`, `requestId`, `stop_reason`. `summary`: compaction summary (no timestamp). `system`: hook output, errors. `file-history-snapshot`, `attachment`, `queue-operation` and others: skip or store as unknown. |
| Tokens | `message.usage`: `input_tokens` → `input_fresh`; `cache_read_input_tokens` → `cache_read`; `cache_creation_input_tokens` → `cache_write`; `output_tokens` → `output`. If `usage.cache_creation.ephemeral_5m_input_tokens` / `ephemeral_1h_input_tokens` exist, map them to `cache_write` / `cache_write_1h` (their sum should equal `cache_creation_input_tokens`) so they can be priced separately. |
| ⚠️ Trap 1 | **One API response is split across several lines** (one per content block), and every line repeats the same `message.id` and the same `usage`. **Dedupe by `message.id`** (fallback `requestId`, then `uuid`), otherwise totals are 2–3× too high. |
| ⚠️ Trap 2 | **Resuming a session copies the whole previous conversation into the new file.** Dedupe events globally by `uuid` and tokens by `message.id`. Use a valid recorded `sessionId` in primary transcripts to assign copied rows to the original, independent of scan order. Mark the new session "continued from <original>" and collapse the inherited part in the transcript. |
| ⚠️ Trap 3 | Timestamps are not guaranteed to be in order (see ADP-5). |
| ⚠️ Trap 4 | **Claude Code deletes transcripts older than 30 days by default** (`cleanupPeriodDays`). The app must archive (§6.4). |
| Thinking | Default off. Privacy can opt into complete nonempty Claude plaintext `thinking` blocks of at most 8 KiB on the next scan. Opaque or oversized blocks are omitted. Thinking is distinct from replies and never changes token accounting, status, topics or latest progress. Turning the option off removes all indexed thinking, including archived copies. |
| Status signals | `stop_reason = tool_use` with no later matching `tool_result` → tool running or waiting for approval; `end_turn` → turn finished; API-error records → failed. |
| Resume command | `cd "<cwd>" && claude --resume <sessionId>` |

### 5.5 Adapter: Codex (CLI and desktop app) (ADP-CX)

| Item | Details |
|---|---|
| Root | `~/.codex` (user may add the directory a `CODEX_HOME` points to; see EXP-1) |
| Session files | `sessions/YYYY/MM/DD/rollout-<time>-<uuid>.jsonl`; `archived_sessions/rollout-*.jsonl` (archived sessions, flat). Some versions may write compressed `.jsonl.zst` — **check whether any exist on the machine first**; only then add zstd (SEC-4) and treat those files as immutable. |
| Validation | The first line must have `type = session_meta`; otherwise skip the file. |
| Envelope | `{ "timestamp", "type", "payload" }` |
| `session_meta` | `payload.id` (session id), `cwd`, `originator` (CLI vs desktop app etc.), `cli_version`, `source`, `model_provider`, and git info when present (commit, branch, repository URL). |
| `turn_context` | `model`, `effort`, `approval_policy`, `sandbox_policy`, `cwd`: the model used per turn. |
| Transcript text | **Use `event_msg`:** `user_message` (`payload.message`) and `agent_message` (`payload.message`). `response_item` records with `type = message` are model-facing copies (assistant ones duplicate `agent_message`; user ones are mostly injected environment context). **Never index both channels.** Fall back to usable `response_item` text until the session has a usable `event_msg` transcript message; token and task records alone do not pick the transcript channel. |
| Tools | `response_item` `function_call` / `custom_tool_call` (`name`, `arguments` as a JSON string, `call_id`) paired with `*_output` by `call_id`. `exec_command` → command; `apply_patch` → file changes (parse patch headers for paths and +/- line counts). MCP calls: join `namespace` and `name` into `mcp__<server>__<tool>`. |
| Other events | `task_started`, `task_complete` (`last_agent_message`, `duration_ms`), `exec_command_end`, `patch_apply_end`, error events, `compacted` (compaction summary). |
| Tokens | `event_msg` with `payload.type = token_count`: **use only `info.last_token_usage`** (this response); `info.total_token_usage` is for reconciliation only. `input_tokens` **includes** cached input: `input_fresh = input_tokens − cached_input_tokens`, `cache_read = cached_input_tokens`, `output = output_tokens`, `reasoning = reasoning_output_tokens` (part of output — do not add it again). |
| ⚠️ Trap | `info` may be `null`: such events carry no tokens (still read their `rate_limits`). If `total_token_usage.total_tokens` equals the previous event's, it is a duplicate emission — skip. **Never sum `total_token_usage` across events** (grows quadratically). |
| Rate limits | `rate_limits` on `token_count` events: `primary` / `secondary` with `used_percent`, `window_minutes`, `resets_at`, plus `plan_type` etc. Store in `rate_limit_snapshots` for the headroom readout (§11.4). |
| Context | `info.model_context_window` + latest input size → context usage %. |
| Metadata DB | `~/.codex/state.sqlite` (thread titles, git info; schema as found locally). **Optional:** read from a snapshot (§6.6) to enrich titles; failures must not affect ingestion. |
| Resume command | `cd "<cwd>" && codex resume <id>` |

### 5.6 Adapter: Grok Build (ADP-GK)

| Item | Details |
|---|---|
| Root | `~/.grok` (`GROK_HOME` can relocate it; user may add custom roots) |
| Session folders | `sessions/<URL-encoded cwd>/<session-id>/` — one folder per session, grouped by working directory. Session ids are usually UUIDv7. |
| Directory | URL-decode the group folder name to get `cwd`. If the encoded name exceeds 255 bytes, the group folder is "slug + hash" and the original path is stored in a `.cwd` file inside it — **when `.cwd` exists, it wins**. |
| `summary.json` | Session index: summary and generated title, model ID, created/updated timestamps, message counts, parent reference for forked or restored sessions → title, model, times, parent/child links. Rewritten as a whole; handle as "rewritten" per ADP-2. |
| `updates.jsonl` | **Authoritative conversation log** (ACP session-update stream: conversation + tool calls), append-only → transcript, tool calls, incremental reads. Messages may arrive as streamed chunks; join by message id before indexing. |
| `chat_history.jsonl` | Raw messages sent to the model; duplicates `updates.jsonl` — **do not index**; fallback only when `updates.jsonl` is missing. |
| `signals.json` | Session-level token usage and tool/turn counters (cumulative). |
| `plan.json` | Todo list (pending / in progress / completed / cancelled) → show current todos under "latest progress". |
| Skip | `rewind_points.jsonl` (file snapshots, large), `feedback.jsonl`, `compaction_checkpoints/`. `subagents/` holds only subagent metadata; child sessions live in the normal sessions tree and are linked through the parent reference. |
| Tokens (preferred) | If `updates.jsonl` or `chat_history.jsonl` carries per-response usage fields (names as found locally), record per call with `precision = call`. |
| Tokens (fallback) | `signals.json` is cumulative. While the app runs, diff it on every change and record the delta at that time (`precision = snapshot`). Deltas accumulated while the app was not running are recorded at the `summary.json` updated time (`precision = checkpoint`). A decrease means the session was rewound — never emit negative values. Whether input includes cached tokens must be verified locally and written to `docs/FORMATS.md`. |
| ⚠️ Trap | `/rewind` truncates the conversation; `/fork` copies it into a new session → dedupe events by id, mark the new session "forked from <original>", collapse the inherited part. |
| Resume command | `cd "<cwd>" && grok --resume <session-id>` |

### 5.7 Adapter: GitHub Copilot CLI (ADP-CP)

| Item | Details |
|---|---|
| Root | `~/.copilot` (user may add the directory a `COPILOT_HOME` points to). The macOS Copilot App uses the same layout; `producer` and similar fields tell the entry points apart. |
| Session files | `session-state/<session-id>/events.jsonl` (append-only during a session; may be recreated on restart); sibling `workspace.yaml` (user-renamed title etc.; fields as found locally), plans, checkpoints. |
| Metadata DB | `session-store.db` (SQLite): **optional**, snapshot read for enrichment. |
| Envelope | `{ "type", "data", "id", "timestamp", "parentId", "agentId"? }` |
| Main events | `session.start` (`sessionId`, `copilotVersion`, `startTime`, `context.cwd`, …), `session.resume`, `session.context_changed`, `user.message` (`content` is what the user typed; `transformedContent` includes injected context — **index `content` only**), `assistant.message`, `assistant.turn_start` / `turn_end`, `tool.execution_start` (`toolName`, `arguments`) / `tool.execution_complete` (success), `session.task_complete` (`summary`, `success` — the agent's own completion summary, used directly as "latest progress"), `session.compaction_complete`, `session.model_change`, `subagent.started` / `completed`, `skill.invoked`, `session.shutdown`. |
| Tokens (preferred) | Per-call `session.usage_record` events; dedupe by event `id`. Use the explicit model in the event data, including `data.usage.model`, before falling back to the session model. A valid call without a model remains in exact token totals and is unpriced. Reconcile it only when one model's remainder covers all its counters after subtracting named calls and usage already accounted for before the call. Recheck pending calls when a unique match consumes that model's capacity. A batch can also be reconciled when a complete assignment accounts for each model's remaining usage in every component and leaves previously credited history intact. This proof never assigns a model or price to a call. Later checkpoints may establish coverage that an earlier sample did not. |
| Tokens (fallback) | `data.modelMetrics` on `session.shutdown` (and `session.usage_checkpoint`): per model `usage.inputTokens / outputTokens / cacheReadTokens / cacheWriteTokens / reasoningTokens`. **These are cumulative:** a resumed session appends more shutdown events, so diff consecutive events per model and keep only increases; ignore repeated event ids and decreasing values. Fallback data has session-level time precision; record it at the shutdown time with `precision = checkpoint` (drawn with hatching, §11.4). |
| ⚠️ Accounting | `inputTokens` **includes** cache reads and writes: `input_fresh = inputTokens − cacheReadTokens − cacheWriteTokens`; `reasoningTokens` is part of `outputTokens`. Records stamped with `agentId` (subagents) are already included in the parent totals — **do not count them twice**. |
| Resume command | `cd "<cwd>" && copilot --resume <sessionId>` |

### 5.8 Future adapters (not in v1; keep the interface ready)

Possible later: VS Code Copilot Chat (`~/Library/Application Support/Code/User/workspaceStorage/<hash>/chatSessions/`; no per-request token counts stored locally, estimate only), Aider, OpenCode. **Explicitly out of scope:** Gemini CLI / Antigravity, Cursor. Adding an agent = one new type conforming to `AgentAdapter` + fixtures + tests, **without changing core logic in other modules**.

```swift
protocol AgentAdapter: Sendable {
  static var kind: AgentKind { get }
  static var parserVersion: Int { get }
  /// Find this agent's session files (and optional sidecar files) under a root
  func discover(root: URL) async throws -> [SourceFile]
  /// Parse one file from a checkpoint and emit normalized records; must be idempotent
  func parse(_ file: SourceFile, from checkpoint: Checkpoint?) -> AsyncThrowingStream<NormalizedRecord, Error>
  /// Text for "Copy Resume Command"
  func resumeCommand(for session: SessionRecord) -> String?
}
```

---

## 6. Data storage (decided)

### 6.1 Decision and rationale

**Decision:** raw data always stays in each agent's own directory, read-only. The app keeps **its own SQLite database** (WAL mode, accessed through GRDB) holding normalized sessions, events, token records, rollups, an FTS5 full-text index, and a **long-term archive** of sessions whose source files have been deleted.

| Option | Verdict | Reason |
|---|---|---|
| SQLite + GRDB + FTS5 | ✅ chosen | Local and mature; FTS5 supports custom tokenizers (Chinese), snippets and bm25 ranking; fast bulk writes; `ValueObservation` suits a live UI. |
| SwiftData / Core Data | ❌ | No full-text search; hard to control bulk inserts and aggregate queries at millions of rows. |
| Core Spotlight | ❌ | Puts private content into a system-wide index; violates SEC-7. |
| Re-scan raw files every time | ❌ | Slow, and Claude Code deletes raw transcripts after 30 days by default, so history would be lost. |
| Whole-database encryption (SQLCipher) | ❌ (v1) | The raw data is already plaintext on this Mac; the database sits in the sandbox container, which macOS (14+) protects from other apps without user consent; FileVault covers the disk. §12 adds masking and exclusions. |

### 6.2 Location and files

```
~/Library/Containers/<bundle-id>/Data/Library/Application Support/AgentDashboard/
  ├── index.sqlite          # the only database (archive, index, rollups)
  ├── index.sqlite-wal
  ├── index.sqlite-shm
  └── snapshots/            # temporary copies of other apps' SQLite files; deleted after use
```

Settings live in `UserDefaults`; security-scoped bookmarks live in the `sources` table.

### 6.3 Schema (initial migration `v1`)

```sql
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

CREATE TABLE sources (
  id INTEGER PRIMARY KEY,
  agent TEXT NOT NULL,                 -- claude_code | codex | copilot | grok_build | ...
  label TEXT NOT NULL,
  root_path TEXT NOT NULL,
  environment TEXT NOT NULL DEFAULT 'Local',
  path_mappings_json TEXT NOT NULL DEFAULT '[]',
  env_rules_json TEXT NOT NULL DEFAULT '[]',    -- EnvironmentRule list (EXP-1)
  access_kind TEXT NOT NULL,           -- default_location | bookmark
  bookmark BLOB,
  enabled INTEGER NOT NULL DEFAULT 1,
  last_scan_at INTEGER, status TEXT, last_error TEXT,
  UNIQUE(agent, root_path)
);

CREATE TABLE source_files (
  id INTEGER PRIMARY KEY,
  source_id INTEGER NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
  rel_path TEXT NOT NULL,
  role TEXT NOT NULL,                  -- session | subagent | prompt_history | sidecar | metadata_db
  inode INTEGER, size INTEGER, mtime_ns INTEGER,
  read_offset INTEGER NOT NULL DEFAULT 0,
  last_seq INTEGER NOT NULL DEFAULT -1,  -- preserve file order across restarts (ADP-2/5)
  previous_ts INTEGER,                 -- preserve inherited UTC timestamp across restarts
  parser_version INTEGER NOT NULL,
  state TEXT NOT NULL,                 -- ok | partial | error | gone
  unknown_records INTEGER NOT NULL DEFAULT 0,
  last_error TEXT,
  UNIQUE(source_id, rel_path)
);

CREATE TABLE projects (
  id INTEGER PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,            -- normalized repository URL if known, else root path
  root_path TEXT,                      -- host path (after path mapping)
  display_name TEXT NOT NULL,          -- default: last path component
  repo_url TEXT,
  first_seen_at INTEGER, last_active_at INTEGER,
  pinned INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE sessions (
  id INTEGER PRIMARY KEY,
  agent TEXT NOT NULL,
  native_id TEXT NOT NULL,             -- the agent's own session id
  source_id INTEGER NOT NULL REFERENCES sources(id),
  file_id INTEGER REFERENCES source_files(id),
  project_id INTEGER REFERENCES projects(id),
  parent_session_id INTEGER REFERENCES sessions(id),      -- subagents
  resumed_from_session_id INTEGER REFERENCES sessions(id), -- resume / fork
  entrypoint TEXT,                     -- cli | desktop | app | ... (from originator/producer)
  environment TEXT NOT NULL,
  cwd TEXT, git_branch TEXT, git_sha TEXT,
  title TEXT, title_source TEXT,       -- agent | first_prompt | user
  first_prompt TEXT,                   -- reserved, never written: titles read the first prompt event (§10.1, DEV-165)
  started_at INTEGER, last_event_at INTEGER, ended_at INTEGER,
  status TEXT NOT NULL,                -- running | waiting | completed | failed | unknown
  status_reason TEXT,                  -- e.g. pending_tool_approval | turn_ended | error
  model_primary TEXT, cli_version TEXT,
  turn_count INTEGER DEFAULT 0, message_count INTEGER DEFAULT 0, tool_count INTEGER DEFAULT 0,
  tokens_input_fresh INTEGER DEFAULT 0, tokens_cache_read INTEGER DEFAULT 0,
  tokens_cache_write INTEGER DEFAULT 0, tokens_cache_write_1h INTEGER DEFAULT 0,
  tokens_output INTEGER DEFAULT 0, tokens_reasoning INTEGER DEFAULT 0,
  cost_micro_usd INTEGER DEFAULT 0,    -- list-price estimate (§8.4), 1e-6 USD
  context_window INTEGER, context_used INTEGER,
  latest_summary TEXT,                 -- reserved, never written: Overview reads the latest summary event (§10.3, DEV-165)
  source_deleted_at INTEGER,           -- when the agent cleaned up the raw file
  UNIQUE(agent, native_id)
);
CREATE INDEX sessions_last_event ON sessions(last_event_at DESC);
CREATE INDEX sessions_project ON sessions(project_id, last_event_at DESC);
CREATE INDEX sessions_status ON sessions(status);

CREATE TABLE events (
  id INTEGER PRIMARY KEY,
  session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  seq INTEGER NOT NULL,                -- order within the file
  ts INTEGER NOT NULL,                 -- UTC ms
  kind TEXT NOT NULL,                  -- user | assistant | tool_call | tool_result | summary | system | error | prompt_history | unknown
  tool_name TEXT,
  text TEXT,                           -- searchable text (truncated per ADP-7)
  meta_json TEXT,                      -- small structured fields: command, path, +/- lines, exit code, duration, inherited flag, ...
  blob_id INTEGER REFERENCES blobs(id),
  dedupe_key TEXT NOT NULL UNIQUE
);
CREATE INDEX events_session_seq ON events(session_id, seq);
CREATE INDEX events_ts ON events(ts);

CREATE VIRTUAL TABLE events_fts USING fts5(
  text, tool_name,
  content='events', content_rowid='id',
  tokenize='agentdash'                 -- custom tokenizer, §9.2
);
-- keep events_fts in sync with events via insert/update/delete triggers

CREATE TABLE blobs (                   -- compressed archive of large tool outputs
  id INTEGER PRIMARY KEY,
  codec TEXT NOT NULL DEFAULT 'lzfse',
  raw_len INTEGER NOT NULL,
  data BLOB NOT NULL
);

CREATE TABLE file_touches (
  session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  path TEXT NOT NULL, op TEXT NOT NULL,         -- read | edit | write | delete
  count INTEGER NOT NULL, lines_added INTEGER DEFAULT 0, lines_removed INTEGER DEFAULT 0,
  last_ts INTEGER NOT NULL,
  PRIMARY KEY(session_id, path, op)
);

CREATE TABLE commands (
  id INTEGER PRIMARY KEY,
  session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  ts INTEGER NOT NULL, command TEXT NOT NULL,
  exit_code INTEGER, duration_ms INTEGER, status TEXT
);

CREATE TABLE token_events (
  id INTEGER PRIMARY KEY,
  session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  agent TEXT NOT NULL, project_id INTEGER, model TEXT,
  ts INTEGER NOT NULL,
  input_fresh INTEGER NOT NULL DEFAULT 0, cache_read INTEGER NOT NULL DEFAULT 0,
  cache_write INTEGER NOT NULL DEFAULT 0, cache_write_1h INTEGER NOT NULL DEFAULT 0,
  output INTEGER NOT NULL DEFAULT 0, reasoning INTEGER NOT NULL DEFAULT 0,
  precision TEXT NOT NULL DEFAULT 'call',        -- call | snapshot | checkpoint
  cost_micro_usd INTEGER NOT NULL DEFAULT 0,     -- 1e-6 USD
  price_status TEXT NOT NULL DEFAULT 'unpriced', -- priced | approx | unpriced
  price_ref TEXT,                                -- matched price entry: model id + effectiveFrom
  dedupe_key TEXT NOT NULL UNIQUE
);
CREATE INDEX token_events_ts ON token_events(ts);

CREATE TABLE token_minute (            -- per-minute rollup; charts query this table
  bucket INTEGER NOT NULL,             -- UTC minute (epoch / 60)
  agent TEXT NOT NULL, project_id INTEGER NOT NULL DEFAULT 0, model TEXT NOT NULL DEFAULT '',
  input_fresh INTEGER NOT NULL, cache_read INTEGER NOT NULL, cache_write INTEGER NOT NULL,
  cache_write_1h INTEGER NOT NULL, output INTEGER NOT NULL, reasoning INTEGER NOT NULL,
  cost_micro_usd INTEGER NOT NULL, unpriced_tokens INTEGER NOT NULL,
  calls INTEGER NOT NULL, has_coarse INTEGER NOT NULL DEFAULT 0,   -- contains snapshot/checkpoint data
  PRIMARY KEY(bucket, agent, project_id, model)
);
-- hour/day statistics aggregate token_minute in SQL; add materialized token_hour / token_day only if NFRs require it

CREATE TABLE rate_limit_snapshots (
  ts INTEGER NOT NULL, agent TEXT NOT NULL, limit_id TEXT NOT NULL,
  window TEXT NOT NULL,                -- primary | secondary
  window_minutes INTEGER, used_percent REAL, resets_at INTEGER, plan_type TEXT,
  PRIMARY KEY(agent, limit_id, window, ts)
);

CREATE TABLE session_keywords (        -- legacy labels from before live topics: a fallback until the session's topics refresh (DEV-165)
  session_id INTEGER NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  term TEXT NOT NULL, weight REAL NOT NULL,
  PRIMARY KEY(session_id, term)
);
CREATE TABLE term_df (term TEXT PRIMARY KEY, df INTEGER NOT NULL);   -- document frequency for keywords

CREATE TABLE saved_searches (id INTEGER PRIMARY KEY, name TEXT NOT NULL, query TEXT NOT NULL, sort TEXT);
CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT);   -- incl. pricing_hash, pricing_source, pricing_updated_at
```

### 6.4 Archive and retention (FR-STO-1)

- When an agent deletes a raw file (file gone, parent folder still present), mark the session `source_deleted_at`, **keep its content in the database**, and show an "Archived" marker in the UI.
  Confirm absence below the pinned, accessible source parent. An unavailable parent or a symlink is insufficient. If the file returns, replay it and clear the archive marker only for sessions found in that file.
- Retention setting: forever (default) / 365 / 180 / 90 days. Expired sessions are deleted with their events and token records; rollup tables are kept so long-range charts stay continuous.
  Count days from confirmed archival and apply the policy at launch and periodically
  while the app is open. Preserve numeric usage by source and workspace, including
  precise time-range boundaries and stored costs, separate from expired transcripts.
  Session counts describe the surviving indexed sessions. Fingerprints prevent
  explicit rescans from duplicating expired content or usage. A confirmed manual
  clear or matching privacy exclusion also removes the affected retained totals.
- Settings shows the database size and offers: "Clear a project's data", "Clear a source's data", "Clear everything".
  Each clear previews a scope and requires confirmation with active indexing stopped.
  Project scope uses the current Projects membership. Clear removes selected
  transcripts and attributable usage; unrelated records and source grants,
  saved searches, prices and settings remain. Clear everything also removes
  agent-wide readouts and aggregate-only legacy usage. The next independently
  requested scan may restore data from original files that are still present.
  Archived sessions without an original file cannot be restored.

### 6.5 Two kinds of rebuild

| Action | What it does | Data loss? |
|---|---|---|
| Rebuild index | Rebuild `events_fts`, `token_minute` and keywords from the `events` / `token_events` tables and detached archive rollups | No |
| Full rescan | Re-parse raw files (idempotent upserts); archived sessions are kept | No |

Rebuild runs in one app-index transaction, uses stored quotes and masked
topic inputs, and refuses replacement when historical usage is unbacked.
Full rescan replays files in enabled Claude, Codex and Copilot sources using their current
read-only authorization. A watched source replays in its existing worker;
a stopped source runs one pass and stays stopped afterward.

### 6.6 Reading other apps' SQLite (Codex `state.sqlite`, Copilot `session-store.db`)

A WAL-mode database still needs to write its `-shm` file even when opened read-only, which the read-only sandbox exception does not allow. Copy `x.sqlite`, `-wal` and `-shm` into `snapshots/`, open the copy with `mode=ro`, delete it afterwards. Refresh at most every 60 s. Failures are only shown in the health panel and never block ingestion.

---

## 7. Ingestion pipeline (near real time)

1. **Launch:** for each enabled source the user left indexing (DEV-109), resolve its access → run `discover` on its root → diff against `source_files` → queue new and changed files, **most recently modified first** so recent sessions appear quickly. A stopped or newly registered source waits for an explicit start.
2. **Watch:** one FSEvents stream per root. Use validated, private root-relative file hints to debounce per file (JSONL 300 ms; whole-file JSON rewrites 1 s). Rescan the root on lost, coalesced or ambiguous events. File hints are not authorization to open a path. A hint for an unknown path re-runs discovery; that pass imports new and hinted files plus files a reset, an older parser or a failed import left behind, archives missing transcripts and records the scan, but unlike a rescan it does not re-import files that are already up to date (DEV-166).
3. **Read:** JSONL incrementally per ADP-2; rewritten JSON files are re-parsed and upserted by dedupe key.
   JSONL checkpoints retain file identity, parser version, previous timestamp and bounded decoder state. Read the expected checkpoint before opening and taking the file snapshot; compare it again in the write transaction. Only complete lines advance the position. A batch that loses a race to another scan cannot change indexed records or the checkpoint.
4. **Write:** batch normalized records; in the same transaction update `sessions` aggregates, `token_minute`, `file_touches`, `commands`, and cost fields.
5. **Derive:** after new events, recompute status after a 2 s debounce (§10.4) and keywords after 30 s (§10.2).
6. **Timers:** every 15 s re-evaluate status of running/waiting sessions (silence alone changes status); every 60 s refresh metadata-DB snapshots.
7. **Progress:** during the first full index, the toolbar shows progress (files done / total, MB/s) and can be paused.

Target: **≤ 2 s** from an agent writing a file to the UI updating (NFR-2).

---

## 8. Data model, token and cost accounting

### 8.1 Token fields

| Field | Meaning |
|---|---|
| `input_fresh` | Input that did not hit the cache |
| `cache_read` | Input served from cache |
| `cache_write` | Input written to cache (5-minute cache, or all cache writes when the agent does not split them) |
| `cache_write_1h` | Input written to the 1-hour cache (only when the record splits it out; otherwise 0) |
| `output` | Output (**includes** reasoning tokens) |
| `reasoning` | Reasoning tokens; a subset of `output`, for display only, never added again |
| **total** | `input_fresh + cache_read + cache_write + cache_write_1h + output` |

### 8.2 Display rules (confirmed: totals include cache)

- Every "total" **includes cache reads and cache writes**.
- Every total can be broken down into fresh input / cache write / cache read / output (tooltip, segmented bar under the total readout, detail table).
- Cache hit rate = `cache_read ÷ (input_fresh + cache_read + cache_write + cache_write_1h)`.
- Cache savings = Σ `cache_read × (model input price − cache read price)` (requires the price table).
- Input : output = `(total − output) : output`.
- Chart metric switch: **Tokens (default) / Output only / Cost**. Readouts, curves and the table all follow the selected metric.

### 8.3 Throughput (tok/min)

- Each `token_event` lands in the minute of its timestamp.
- Smoothing happens only at display time (raw data unchanged): 1H uses a 3-minute moving average; 24H uses 5-minute buckets converted to tok/min.
- Data with `precision` other than `call` (Copilot and Grok Build fallbacks) is excluded from peak calculations and drawn separately with hatching.

### 8.4 Cost (FR-COST)

- Cost = an **estimate from the vendors' public API list prices**. The UI always labels it "estimated at list price". Subscription plans (Claude, ChatGPT, Copilot, SuperGrok, …) are billed differently.
- Each `token_event` gets its cost when written, stored as integer micro-USD (1e-6 USD); rollups accumulate it.
- Formula (prices are USD per million tokens):
  `cost = (input_fresh × input + cache_read × cacheRead + cache_write × cacheWrite5m + cache_write_1h × cacheWrite1h + output × output) ÷ 1,000,000`. Reasoning tokens are already inside `output`.
- If a cache price is missing in the table, price cache reads and writes at the input price and mark `approx`.
- Tiers: if a call's prompt tokens (`input_fresh + cache_read + cache_write + cache_write_1h`) exceed a tier's `whenPromptTokensAbove`, the whole call uses that tier. Data with non-`call` precision can only use base prices and is marked `approx`.
- No matching model → `unpriced`: cost 0, tokens counted as "unpriced tokens"; the UI warns and Settings lists those models.
- Copilot: sessions record the underlying model (claude-*, gpt-*, …); price them at that vendor's list price as an "API-equivalent cost". If records contain Copilot's own billing units (e.g. premium request counts), show them separately; never mix them into USD.
- When the verified price table changes, apply it to new records immediately and backfill previously unpriced `token_events` in the background. Commit each quote and its rollups together. Preserve the original rates of records with an existing quote (§8.5). Settings shows when estimates are updating.
- Display currency: USD by default; may switch to a currency that the price table lists with a static rate (e.g. CNY), showing the rate date. **Exchange rates are never fetched.**

### 8.5 Price table interface (static file, updated periodically by an agent)

Price tables are UTF-8 JSON. Validation rejects duplicate decoded object member
names before decoding prices or aliases.

**Load order:**

1. External file `~/.config/agent-dashboard/pricing.json` (preferred). Read through a read-only sandbox exception (§12.1) and watched with FSEvents; edits apply immediately.
2. The bundled `pricing.json` (copied from the repository's `pricing/pricing.json` at build time), used when the external file is missing or invalid.
3. If validation fails, keep using the last valid table when available and show the errors in Settings → Pricing. With no last valid table, fall back to a valid bundled table. If the watched directory does not exist yet or watching fails, Settings offers a manual reload.

**Files in the repository:**

```
pricing/
├── pricing.json           # the only price data to maintain (updated by an agent)
├── pricing.schema.json    # JSON Schema
└── UPDATE_PLAYBOOK.md     # instructions for the agent that updates prices
Tools/pricing/             # command-line tools (Swift, reuse ADPricing)
├── validate               # schema, effective dates, match conflicts; prints the impact on historical cost
├── models-seen            # list model IDs and priced/unpriced volume from an approved standalone app index copy
└── install                # with --apply, validate and atomically set ~/.config/agent-dashboard/pricing.json
```

**Format** (all prices in the example are 0 — **not real prices; do not copy**):

```json
{
  "$schema": "./pricing.schema.json",
  "schemaVersion": 1,
  "currency": "USD",
  "unit": "per_million_tokens",
  "updatedAt": "2026-11-17",
  "displayCurrencies": [
    { "code": "CNY", "ratePerUSD": 0, "asOf": "2026-11-17" }
  ],
  "aliases": { "<alias found in agent records>": "<canonical model id>" },
  "models": [
    {
      "id": "anthropic/claude-opus",
      "vendor": "anthropic",
      "displayName": "Claude Opus",
      "match": ["claude-opus-*"],
      "prices": [
        {
          "effectiveFrom": "2026-01-01",
          "input": 0, "output": 0,
          "cacheRead": 0, "cacheWrite5m": 0, "cacheWrite1h": 0,
          "tiers": [
            { "whenPromptTokensAbove": 200000, "input": 0, "output": 0,
              "cacheRead": 0, "cacheWrite5m": 0, "cacheWrite1h": 0 }
          ],
          "source": "<official vendor pricing page URL>",
          "checkedAt": "2026-11-17"
        }
      ]
    }
  ]
}
```

**Rules:**

- Prices are always `currency` (USD) per million tokens. `input`, `output`, `source`, `checkedAt` are required; the rest is optional.
- `match` holds glob patterns applied to the normalized model ID (lower-case, provider prefixes such as `anthropic/`, `openai/`, `xai/` removed). When several entries match, the most specific wins (most non-wildcard characters); ties go to the earlier entry. `aliases` are applied before `match`.
- `prices` are chosen by `effectiveFrom`: the latest entry not later than the call's date (UTC). **Updates only append new entries; existing entries are never edited**, so historical costs never change.
- A time-limited price can specify `effectiveUntil` (exclusive UTC date, strictly after `effectiveFrom`). If the selected entry has expired and no newer entry applies, mark usage unpriced. Do not fall back to an older rate.
- Within a model, `effectiveFrom` values are unique; `tiers` are sorted by threshold ascending.

**`UPDATE_PLAYBOOK.md` must describe these steps** (for the agent that updates prices):

1. Run `Tools/pricing/models-seen --index-snapshot COPY` on an approved standalone app index copy to get the models actually indexed on this Mac. The developer tool reads only accounting columns; it does not read a live WAL database.
2. Take prices only from official vendor pricing pages (Anthropic, OpenAI, xAI; for Copilot, the underlying model's vendor). No third-party aggregators.
3. Price changed → append a new `prices` entry (`effectiveFrom` = the vendor's effective date, or today if unknown). New model → add a `models` entry.
4. Update `updatedAt`; update `displayCurrencies` static rates and dates if needed.
5. Run `validate`: no errors, and `models-seen` reports no unpriced models (explain in the PR if a model has no public price). Then run `install`.
6. Open a PR listing the changed prices, their source links, and the historical-cost impact printed by `validate`.

---

## 9. Search

### 9.1 Behavior (FR-SR)

- Toolbar search field; searches as you type (150 ms debounce); Return pins the query.
- While a search is open, committed changes to indexed events and search metadata refresh the current result page. Coalesce bursts of changes; restart at the first page if the current result page disappears.
- Results are grouped by session: "12 matches in 6 sessions". Each session shows its best snippet with highlighted terms.
- Compute exact totals before limiting the displayed groups. Mask the complete snippet candidate before highlighting or taking an excerpt.
- Opening a session scrolls the transcript to the first match. The up/down buttons move between matching events in that session using transcript order and show the current position. Only a bounded transcript page is loaded at each match. When the index changes, keep the current event if it still matches; otherwise restart at the first match.
- Sort: relevance (default) / most recent / token volume.
  Sort matching sessions before paging. Token volume includes cached input and output; changing sort does not change match order inside a transcript.
- Keep the result list in place while a new query loads. Hide stale rows while waiting.
  Adjacent pages can share a ranked snapshot; continue checking the displayed page against new commits.
- A query can be saved as a "Smart Group" in the sidebar.
  Save the validated query as entered with its sort order, then run it against the current index whenever the group is opened. Removing a group removes only the saved query.

### 9.2 Chinese tokenization (must be done right)

FTS5's built-in `unicode61` treats a run of Chinese characters as one token, so searching "登录" misses "修复登录问题". Wrap `unicode61` with GRDB's `FTS5WrapperTokenizer`:

- CJK runs: split into **overlapping bigrams** (keep single characters for length-1 runs). "修复登录问题" → 修复 / 复登 / 登录 / 录问 / 问题. Queries use the same tokenizer, so "登录" matches; longer queries become an ordered bigram phrase, i.e. substring matching.
- Latin text and code identifiers: lower-case; besides the whole token, also emit the parts of `camelCase`, `snake_case`, `kebab-case` (`verifyAndRotate` → verifyandrotate / verify / and / rotate) so partial names match.
- Paths: split on `/` and `.`, and also keep the whole file name (`auth.ts`).
- Unit tests MUST cover: two-character Chinese words, long Chinese sentences, mixed Chinese/English, camelCase, paths, emoji.

### 9.3 Query syntax (full table in Appendix B)

Free text plus filters; filters render as native tokens in the search field
(`.searchable(text:tokens:)`). Opening or submitting a valid query renders
recognized filter clauses as removable tokens, without changing the active
query. Leave draft text alone while the input method is composing. A mouse
can remove a single filter from Search Filters; quoted phrases, literal
words, repeated filters and a Smart Group’s sidebar scope retain their meaning.

`agent:claude` `project:payments-api` `dir:~/code/x` `env:work` `status:running` `role:user|assistant|tool` `tool:Bash` `file:auth.ts` `model:opus` `after:2026-11-01` `before:2026-11-15` `in:7d` `"exact phrase"` `-exclude` `A OR B`

### 9.4 Ranking

`score = best bm25(events_fts) within the session + 0.1·ln(1 + matches in session) + 0.3·exp(−age_in_days / 14)`; weights live in constants so they are easy to tune. With `role:user`, prompt-history records are searched too.

---

## 10. Session insights (deterministic rules only, no AI)

### 10.1 Title (first line of "what is it about")

Priority: title set by the user in this app → title/summary provided by the agent (Codex metadata DB title, Copilot `workspace.yaml` title, Claude `summary` record, Grok Build `summary.json` title) → first meaningful user prompt (skip slash commands, injected context, empty messages), truncated to 80 characters. `title_source` records the origin; the UI notes "from agent" or "from first prompt" in small text.

Manual titles live in the app index and are not overwritten by source replay.
Reset the override to use the indexed agent title or, if available, a Claude
summary; otherwise use the first eligible indexed user prompt in file order.
Only bounded title fields are read for display. Mask the whole field before
flattening or shortening it. Use the same resolved title in session,
project and menu views.

### 10.2 Main topics (keywords)

- Corpus: user prompts (weight 2), assistant text (weight 1), touched file names (weight 1.5).
- Tokens: English words (length ≥ 3, stop words removed, including common programming stop words), identifier parts, Chinese bigrams (Chinese stop bigrams removed, e.g. 我们, 这个, 一下, 可以, 需要, 然后). Stop-word lists are resource files.
- Scoring: TF-IDF with `tf = ln(1 + count)`, `idf = ln(N / (1 + df))`, N = number of sessions, `df` kept in `term_df`.
- Keep the top 5; skip a term that is a substring of a higher-ranked term.
- Shown as chips; clicking a chip searches for it.
- Refresh weights from the app-owned index after relevant writes, off the ingest
  writer, without waiting for a manual rebuild. A stale calculation cannot
  overwrite newer text. Keep the existing whole-message and file-name masking
  before counting. Session and project chips must match the existing literal
  search in at least one member session.

### 10.3 Latest progress ("what are the latest updates")

Shown on the session Overview tab and on the project page:

1. The agent's own latest summary, if any (Copilot `session.task_complete.summary`, Codex `task_complete.last_agent_message`, Claude compaction summary, Grok Build `summary.json` summary). For Grok Build, also show in-progress and just-completed todos from `plan.json`.
2. The last user prompt (first 200 characters).
3. The last assistant reply (first 300 characters).
4. The last 5 actions: files changed (with +/- lines), commands run (with result and duration).
5. Current branch and last activity time.

The Overview reads a bounded snapshot of one session's index. Preserve the
order of text blocks within the latest recorded message. Join Claude
assistant fragments across lines when they share a producer message ID.
Include recent tool
actions that have no matching structured record. Mask complete fields before
shortening them for display. Omit oversized fields instead of clipping
unmasked text. A topic chip must be able to retrieve its own session.

### 10.4 Status inference

A sandboxed app cannot see other processes, so **status is inferred from file content and activity time only**; hovering the status shows the evidence. All thresholds are configurable.

| Status | Condition (evaluated in order; first match wins) |
|---|---|
| failed | The last turn ended with an error (API error, Codex turn failure/error event, last tool result is an error with no later action) |
| completed | An explicit session end event (e.g. Copilot `session.shutdown`) with no later resumed activity; or the turn ended normally and the session has been silent for > 30 min |
| waiting | A tool call has no result, has been pending for at most 10 minutes, and the session has been silent for > 15 s (reason: **possibly needs approval**, inferred); or the turn ended and the session has been silent for 60 s – 30 min inclusive (reason: **waiting for your reply**) |
| running | Last record within 60 s; or a tool call is in flight for at most 10 minutes, provided no earlier condition matched |
| unknown | None of the above |

Evaluate current activity only: a historical end/error event must not override later
resumed activity. A normal assistant turn end is not an explicit session end.
Silence alone does not prove an approval request; the badge and hover evidence must
say "possibly needs approval" unless the source has an explicit approval signal.
Track concurrent explicit approvals by call ID. A tool result clears only its
matching scoped approval; an unscoped request is tracked separately.
An unanswered tool older than 10 minutes, with no newer activity or other signal,
becomes `unknown`. At exactly 15 s the silence-based approval inference does not apply.

"Needs input" in the menu bar = waiting with reason "possibly needs approval",
an explicit "needs approval" signal, or "waiting for your reply"; preserve the
inference qualification in the displayed evidence.

Settings → Thresholds applies validated whole-second values to both
existing and new indexed sessions. The default thresholds above remain
in effect until changes are saved.

### 10.5 Files and commands

Extracted from tool calls: Claude `Read`/`Edit`/`Write`/`MultiEdit`/`Bash`, Codex `exec_command`/`apply_patch`, Grok Build tool calls in `updates.jsonl`, Copilot `tool.execution_*`. Line counts: Claude `Edit` diffs `old_string` vs `new_string` by line; Codex `apply_patch` counts `+`/`-` lines in the patch.

File entries describe logged tool targets, including requests whose disk outcome
cannot be verified. Repeated scans and resume copies do not add counts. Show
line totals only when all contributing counts are known. A command result
requires an explicit, unique call and completion with the same ID in the same
session and in file order. Missing or ambiguous outcome fields remain blank.
Render only recorded command text and metadata; never run the command or read
a target path named in its arguments.

### 10.6 Context usage

Shown only when determinable: "latest request's total input ÷ model context window". Codex provides `model_context_window`; for other agents use the local "model → context window" table in Settings (user-editable, prefix match on model name). Otherwise show "—".

Use cache-inclusive input for the measured request, excluding output.
Source-reported capacity takes priority. Otherwise use the longest
case-sensitive prefix for the model attached to that request. A newer
request for another model cannot reuse the older model's reported capacity.

---

## 11. UI specification

Design: maintainer-shared Figma prototype. Read node sizes and styles with Figma's design-context tooling.

| Frame | Node |
|---|---|
| 01 · Sessions (default 1120×720) | window `11:2624` |
| 02 · Token Usage (default) | window `11:3422` |
| 03 · Menu Bar | panel `31:847` |
| 04 · Projects (default) | window `55:2454` |
| Minimum window 960×600 | `43:959`, `43:1365` |
| Large window 1440×900 | `45:1641`, `45:2077` |
| Responsive rules panel (Chinese) | `46:2400` |
| Local components | `10:37` |

### 11.1 Window and navigation

- Main window: three-column `NavigationSplitView` (sidebar / list / detail); the Token Usage page uses two columns (sidebar / content).
- Sidebar (after the §18 adjustments):
  - **Library:** Sessions, **Projects**, Token Usage
  - **Agents:** discovered agents with session counts
  - **Environments:** only when there is more than one
  - **Status:** Running / Waiting / Completed / Failed
  - **Smart Groups:** saved searches
  - Sidebar filters narrow the Sessions list even when a session has no
    transcript. A typed query stays within the chosen sidebar filter;
    Smart Groups also save that scope.
- Window default 1120×720, minimum 960×600, no maximum; remember last size and position.

### 11.2 Sessions page

**List:** each row = agent avatar (initials + agent color), title, relative time, `project · branch`, matching snippet (when searching), status badge, tokens and estimated cost. Archived sessions show a small archive icon. A "Group by project" toggle. Use canonical Projects membership, not a path label; sessions without a proven project remain in Ungrouped. Group the current visible page in first-occurrence order and preserve the existing order within each section, selected session, filters and search pagination.

List rows and detail read the same committed, cache-inclusive usage summary. Show the current display currency, label partial or unpriced usage and approximate quotes, and use an empty indicator when no usage was recorded. Search order, pagination and selection are independent of the row's display currency.

**Detail:**

- Header: avatar, title, `agent · full path · branch · environment`, status badge (hover shows inference evidence).
- Meta grid: Started, Turns, Tokens · Cost, Context window. Show both cache-inclusive tokens and the estimated amount as primary values, with the estimate label next to or below the amount. Hover shows the breakdown. Show full context usage and capacity with the percent used on its own line.
  Count each user record once by file sequence. Use stored event quotes and label a subset of priced tokens as a partial estimate.
- Live activity bar (running only): show the latest eligible unanswered tool, its masked command when available, time since that call and time since the latest indexed activity. If no call is known, show the most recent kind of activity and its age. Omit times that cannot be determined. **No process ID** (the sandbox cannot see it).
- Two tabs: **Overview** | **Transcript**.
  - Overview: main-topic chips, latest progress (§10.3), touched files (top 10, with +/-), commands run (top 10), mini token chart for this session.
    Plot up to 72 buckets for the selected session; distinguish session-level estimates. Records without a timestamp still count in the total.
  - Transcript: as in the prototype — user / assistant messages; tool calls collapsed into one row (icon + name + argument summary + result on the right), expandable to indexed input/output, with explicit access to a verified original when the index only has a preview; inherited parts collapsed; match highlighting and navigation. Render Markdown with `AttributedString(markdown:)`, code blocks in monospace; never load external images.
    Keep one 128-entry page in file order, with the event row ID breaking sequence ties. Place a folded tool at its call, with at most one matching result preview. A search hit on the result seeks directly to the call and expands it. Original tool inputs require an unchanged recorded line and a current source grant. They are read only on request, are never added to search or archives, and are shown only if the complete input fits within 256 KiB. Only pair a unique call and following result with the same explicit ID in the same session; keep ambiguous or unscoped child records separate. Pages are scoped to one session; restart from the beginning when a rewrite invalidates the cursor or empties the current older/newer page.

    Show confirmed Claude copies in a separate collapsed section. Page only the
    canonical events that the destination transcript actually recorded, in its
    physical order. No title, relationship or parent timestamp alone establishes
    a copied range. Indexing an available pre-v11 file rebuilds its copy
    references; do not infer missing copy evidence for an already archived
    destination file. Search matches and token accounting remain with the original.
- Bottom buttons:
  - **Copy Resume Command** (primary; ⇧⌘C): copies the shell-quoted command from §5 / Appendix C for a live, resumable session. Use its indexed workspace and current source mapping. Disable the action when the command cannot be formed.
  - **Show in Finder**: asks Finder to select the original record. Use the current registered source grant and verify the indexed regular file's identity, without following symlinks. Disable it for archived sessions and records without a known file; report if the original cannot be verified on click.
  - MAY: "Open folder in Terminal" using only `NSWorkspace.shared.open(_:withApplicationAt:configuration:)`, no Apple Events. If the sandbox does not allow it, skip it and record the decision in `docs/DECISIONS.md`.

### 11.3 Projects page (answers "which directory, and what is going on there")

- List: project name, path, agents used (icons), session count, last activity, tokens and cost for the selected period, latest session title. Projects can be pinned. Pins sort before other projects, preserve activity order within each section, and persist by project identity across restarts and archive expiry.
- Detail:
  - Header: project name, full path, repository URL (if known), branches.
  - Meta grid: Sessions, Agents, Tokens · Cost, Last activity. Main-topics line below it, ranked from the project’s member-session counts and the same document-frequency ledger. Clicking a chip starts a literal library search.
  - **Latest updates timeline**: recent actions from **all agents** in this project merged by time (who, which session, what was done). Show structured commands with their recorded outcomes, and up to three affected paths with known line counts per tool action. Indicate additional targets. Keep the original call time and open its session on click. Only suppress an empty wrapper whose same-session action or outcome is already represented; keep genuine output, unpaired records and ambiguous completions.
  - Tabs: Sessions | Latest updates | Usage. The Sessions tab lists this project's sessions (filter by agent / status); each row shows the same committed session usage as a Sessions-page row (§11.2), independent of the project period. The Usage tab reuses the token chart without crowding the timeline at small window sizes.
  - The project period picker uses the same rolling or custom boundaries as Token Usage. List totals, detail totals and the selected chart share one index snapshot. Resolve current sessions through project membership and retained numbers through the exact saved project fingerprint; never mix unclassified catalog rows into a workspace project. Retained-only projects remain visible without transcripts. Undated records contribute to All totals but are not plotted. Show partial or unavailable prices explicitly.
  - Buttons: Show in Finder, Open Latest Session. Finder requires a current index-proven host directory (including explicit path mappings), a locally verifiable directory and an explicit click. Do not offer a directory target for an unmapped environment or from retained-only records.
- Project identity: if a repository URL is known, the normalized URL is the key (worktrees of the same repository group together, with the worktree name as a tag); otherwise `cwd`. Claude worktree paths look like `<repo>/.claude/worktrees/<name>` and belong to the main repository.
  Resolve workspace groups from the owned index. For a registered default local root and local environment, re-granting access does not change project identity. Normalize unambiguous path spellings before applying mappings. An explicit mapping can join the same host project, including a unique catalog root; keep unmapped environments separate and do not infer which catalog project an ambiguous root belongs to. Prompt-history buckets remain searchable and do not count as project sessions or latest-session targets. The recent timeline uses normalized event time and a stable tie break.

### 11.4 Token Usage page

**Periods** (FR-TK-1): segmented control `1H | 24H | 7D | 30D | 90D | All`, plus a "Custom…" date-range picker. Buckets and units:

| Period | Bucket | Main chart | Y unit |
|---|---|---|---|
| 1H | 1 minute (3-minute smoothing for display) | curves (dyno style) | tok/min |
| 24H | 5 minutes | curves | tok/min |
| 7D | 1 hour | curves | tok/h |
| 30D / 90D | 1 day | bars stacked by agent + cumulative dashed line | tok/day |
| All / Custom | automatic, keep ≤ 500 points | automatic | automatic |

30D and 90D remain exact rolling durations for totals and comparisons. Their
daily chart bars use calendar days in the display time zone, including days that
are shorter or longer than 24 hours. Count only events inside the report range.

The page subtitle states the range explicitly, e.g. "Today 00:00–15:12 · all agents" or "Last 24 hours", so "Today" and "24H" are never confused.

**Readouts** (4 cards, following period and metric):

- Peak throughput: value + time + "all agents combined". With the Cost metric: peak spend rate ($/h).
- Total for the period (cache included): value + change vs the previous period of equal length (up to the same relative time). Caption: cache hit rate + input : output. A thin segmented bar at the bottom shows fresh input / cache write / cache read / output.
- Estimated cost (list price): amount (switchable currency) + change. Caption: cache savings. If there are unpriced tokens, show "N tokens unpriced", linking to Settings → Pricing.
- Limit headroom:
  - With Codex rate-limit data, show used % and reset time for the primary/secondary windows.
  - For other agents use the user-defined "redline" (tok/min per agent): headroom = 1 − (current top agent rate ÷ its redline).
  - Without either, show "Not set" with a link to Settings.

**Main chart** (Swift Charts):

- One colored curve per agent; **thick white line = all agents combined** (area fill + glow); grey dashed line = cumulative for the period (right Y axis).
- Swift Charts has one Y scale: scale the cumulative series into the left axis range, and label the trailing axis with custom `AxisMarks` that map back to real values.
- Redline: dashed red `RuleMark`, per agent or only for the selected agent.
- Peak chips: one small label at each curve's maximum ("TOTAL PEAK 88.2k @ 10:27", …), placed with a simple collision-avoidance search (8 directions × 3 distances; pick the least obstructed) so they never overlap curves, other chips or the NOW line.
- NOW vertical line + current combined value + current cumulative value.
- Hover: values of every agent at that time (`chartOverlay`).
- Non-`call` precision data is drawn as hatched bars, with a legend note "session-level precision".
- Move the live NOW axis every 5 s without reading the index. Refresh data on a committed change or when a record enters or leaves a displayed interval; reuse unchanged chart buckets.

**Metric switch:** Tokens (default) / Output only / Cost (§8.2). With Cost, the Y axis is $/h ($/day for 30D and longer) and the dashed line is cumulative cost. **Filters:** agent menu (in the prototype) and a new project menu.

**Detail table:** group by **agent (default) / project / model**; columns: name, peak, peak time, total (cache included), cache hit rate, cost, share bar, sessions; a totals row at the bottom. In narrow windows hide "peak time" first, then "cache hit rate".

### 11.5 Menu bar panel

Per prototype `31:847`:

- Header: app name + "4 running · 2 waiting · 128 sessions today" + Live badge.
- Search field: Return opens the main window with the query.
- Three readouts: Now (tok/min + active agents), Today (total + estimated cost), Headroom.
- Today's mini chart + legend.
- Active sessions (max 6, then scroll): title, project, status and duration, current rate or "Needs input". Clicking opens the main window on that session.
- Footer: one compact row with Open Dashboard on the left and Settings and Quit on the right. Keep ⌘D, ⌘, and ⌘Q, and show them in the button help.
- Read the full menu snapshot only while the panel is visible. “Now” is rolling 60-second call-level throughput; “Today” starts at local midnight and includes all recorded precision levels.
- While the panel is visible, refresh on relevant commits or at the next time a displayed value changes (trailing-minute boundary, quota expiration, displayed session age, or local midnight). An unchanged idle panel does not query the index on a fixed interval.
- General can show the same tok/min next to the menu bar icon; default off. When enabled, read only the trailing minute of call-level usage for the icon, even with the panel closed. An idle reading waits for usage changes instead of polling the index.
- SHOULD: local notification (UserNotifications, local only) when a session starts needing approval; off by default.

### 11.6 Settings window

| Tab | Content |
|---|---|
| General | Launch at login, menu bar display, time format |
| Sources | Source list (agent, path, environment, status, files, sessions, last scan, unknown records, errors); start / stop indexing, add / remove / rescan; edit path mappings and environment rules |
| Thresholds | Per-agent redline (tok/min); status-inference thresholds; model → context-window table |
| Storage | Database size; archive retention; tool-output size limit; rebuild index; full rescan; clear by project / source / all |
| Privacy | Secret masking (default on); index thinking blocks (default off); excluded paths or projects (globs) |
| Pricing | Active file (external / bundled), `updatedAt`, number of model entries, validation errors; unpriced models with token volume (one-click copy, to hand to an agent); display currency |
| About | Running bundle version/build; read-only display of entitlements in the running app’s signature and whether those establish no network permission |

General applies the system-default, 12-hour or 24-hour clock to absolute
times and period-entry controls. The override changes the hour cycle without
changing the time zone, calendar boundaries, ranges or relative durations.
Both presentation settings are kept in local app preferences.

About validates its own running code offline and reads the signed entitlement
values. An absent, unreadable or unrecognized signature does not verify the
absence of network permission. This display does not replace the release check
in §12.4.

The Sources index counts come from committed checkpoints and session rows,
separate from checking directory access. Show a scan time only when the
index contains one, and report errors without exposing raw source details.

An empty redline in Thresholds disables the manual limit for that agent.
Use positive whole tokens per minute; apply saved values to the menu and
Token Usage without rebuilding indexed usage.

Launch at login is off until the user requests it in General. Use
`SMAppService.mainApp` and show the observed macOS registration status,
including any required approval in System Settings. Disabling it unregisters
future sign-in launches without quitting the app. The App ships no helper
and requests no new entitlement for this feature.

### 11.7 First-run onboarding

Three steps: ① privacy promise (zero network, read-only, data stays on this Mac) → ② detected agent directories with file counts; add other directories (containers, VMs, other `CODEX_HOME`s) with environment labels → ③ start indexing with progress; recent sessions appear first and the user can enter the main window immediately.

Preview counts enumerate authorized directories without opening session
contents. Start only the selected sources, or continue without indexing.
Keep this decision in the app index; an existing indexed library skips setup.

### 11.8 Responsive rules (final in Figma `46:2400`)

- Window default 1120×720, minimum 960×600, no maximum, remember last size.
- Sidebar 240 default, draggable 200–300, collapsible.
- Toolbar search field fills the remaining width, minimum ≈ 200.
- Session list width: 300 at minimum window / 356 default / 420 large (interpolated with window width; remember user drags).
- Session detail narrower than 480, or without room for the four full-width readouts: meta grid becomes 2×2 instead of 1×4. On one row, the facts use their content widths rather than four equal cells.
- Token page content narrower than 760: readout captions hidden.
- Main chart minimum height 220; if it does not fit, the whole page scrolls.
- Detail table: name and share columns split the free width; narrow windows hide columns as in §11.4.
- Menu bar panel fixed width 360; active sessions scroll after 6.
- Everything is in points; Retina scaling is handled by the system.

### 11.9 Visual style

- Follow system light/dark appearance. The prototype is dark; dark mode is the primary QA target, light mode must work.
- Use semantic system colors: `labelColor`, `secondaryLabelColor`, `tertiaryLabelColor`, `windowBackgroundColor`, etc.
- Agent colors: Claude Code = orange (systemOrange), Codex = mint (systemMint), Grok Build = blue (systemBlue), Copilot = purple (systemPurple), combined = white (labelColor), redline = red (systemRed). Future agents use systemTeal / systemIndigo / systemPink / systemBrown in order.
- Fonts: SF Pro; code and commands in SF Mono.
- Icons: SF Symbols.

### 11.10 Keyboard shortcuts

⌘F search · ⌘1 Sessions · ⌘2 Projects · ⌘3 Token Usage · ⌘R rescan · ⇧⌘C copy resume command · ⌘G / ⇧⌘G next / previous match · ⌘, Settings · ⌘D (in the menu bar panel) open the main window.

### 11.11 Empty and error states

Every list and chart needs: first indexing in progress, no data, no search results, source without permission ("Grant access again" button), parse errors ("View details" opens the health panel).

### 11.12 Localization

All user-facing strings go through a String Catalog (`Localizable.xcstrings`). Ship English and Simplified Chinese; macOS picks the language from the user's settings. Dates and numbers use the user's locale and time zone; "today" starts at local midnight.

### 11.13 Dynamic Island (M6)

The optional top-of-display panel complements the menu bar. Hover to see live sessions;
⌘-click opens the same session in the Dashboard. §19 defines what can be shown or
answered at each installation tier, focus behavior, display fit and acceptance.

---

## 12. Privacy and security

### 12.1 Entitlements (shipped baseline and gated M6 changes)

```xml
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.files.user-selected.read-write</key><true/>   <!-- extra folders; read-only in code except the installer's confirmed writes (§19.2) -->
<key>com.apple.security.files.bookmarks.app-scope</key><true/>
<key>com.apple.security.temporary-exception.files.home-relative-path.read-only</key>
<array>
  <string>/.claude/</string>
  <string>/.codex/</string>
  <string>/.copilot/</string>
  <string>/.grok/</string>
  <string>/.config/agent-dashboard/</string>   <!-- pricing.json (§8.5) -->
</array>
```

- `/.config/agent-dashboard/` is only used to read the price table; the app never writes there.
- Temporary-exception entitlements need a justification only in App Store review; this app is distributed with Developer ID for personal use and is not reviewed.
- **Verify in M0** that the signed app can read these directories. If not, fall back to onboarding: let the user pick each directory with `NSOpenPanel` (pre-navigated, hidden files shown) and store bookmarks.
- Hardened Runtime ON with no exceptions in 0.1.x and an I1 Observe-only build.
  A later multi-tier build has one signed entitlement set: selecting Observe at
  runtime must neither use the spool/Automation grants nor request consent.

M6 adds permissions only when the corresponding feature is implemented and EXP-I4
has verified the signed sandboxed build. For Connected/Respond, the only new
home-relative read-write exception is `/.agent-dashboard/island/`; if unavailable,
use a user-selected bookmark to that spool only. No entitlement is added for the
installer: the spool and the in-App installer use user-selected bookmarks to
`~/.agent-dashboard` (a legacy `island` grant still works) and, when the user
installs from Settings, to the agent profile folder (DEV-161). No grant to the
helper binaries. For opt-in precise Jump only, the App may
request `com.apple.security.temporary-exception.apple-events` for
`com.apple.Terminal`, `com.googlecode.iterm2`, and `com.mitchellh.ghostty`,
with `com.apple.security.automation.apple-events` and `NSAppleEventsUsageDescription`.
Consent is per target. No network entitlement, Accessibility grant, helper-side
Automation, or other Hardened Runtime exception. These are planned limits,
not grants in the current product.

### 12.2 Secret masking (default on)

Mask common secret formats at display time (e.g. `sk-…`, `ghp_…`, `github_pat_…`, `AKIA…`, `xox[bp]-…`, `-----BEGIN … PRIVATE KEY-----`, and `.env`-style assignments to variables whose names end in KEY, TOKEN, SECRET or PASSWORD) as `••••••`; click to reveal temporarily. Rules live in `ADPrivacy` with unit tests. By default only the display is masked and the index remains searchable by its original text. A separate default-off control removes recognized credentials from current and newly indexed text.

Apply the display projection to raw text before rendering Markdown or snippets.
Keep dotenv names and trailing comments visible. Single quotes, double
quotes and backticks can enclose multiline values and embedded hashes. When a
quoted secret or private-key block is truncated, hide its remaining content.
Display masking leaves the stored transcript untouched. Opt-in index redaction
updates stored session text, free-form metadata, and search in a single
transaction. It keeps routing identities and token accounting intact. If
opaque decoder state contains a recognized credential, omit it and replay the
file at the next open. Turning off index redaction does not restore removed
values; an explicit future import can read the original files again. This
cleans the live index; it is not physical erasure of historical disk bytes.
Reveal applies to one entry and ends after ten seconds, when the entry leaves
the view, or when the app loses focus.

### 12.3 Exclusions

Settings accepts globs (e.g. `~/work/client-a/**`). Matching sessions are not indexed; already-indexed data is removed immediately.

Rules start with an absolute path or `~/`, expanded against the explicitly
provided host home. `*` and `?` match within a component; `?` consumes one
Unicode scalar. A standalone `**` matches zero or more complete components.
Other characters are literal. Matching is case-sensitive and preserves
Unicode spelling. Rules reject dot components, repeated interior separators
and NUL, and ignore trailing separators. Validate all rules before saving
(at most 64 rules, each at most 4,096 UTF-8 bytes).

For recorded workspace paths, collapse redundant separators and remove `.`
components without accessing the filesystem. With active rules, a relative path,
an implementation-defined `//` prefix, NUL or a `..` component is indeterminate.
Defer indexing when the workspace is indeterminate; only a confirmed match
triggers removal. With no exclusion rules, no path is excluded.

Match both recorded and mapped workspaces. Stop active indexing before
applying a new rule set. Applying rules atomically removes matches from the
local library, including derived search and usage, without touching original
files. Affected files are reconsidered on their next scan. A previously
withheld prefix with missing workspace metadata is replayed when the same
session supplies a trustworthy path. A malformed path alone does not prove
admission or removal. Clearing rules can recover only available source files.
Apply mappings to the same byte-preserving normalized workspaces used by
Projects. A byte-only mapping change applies existing exclusions immediately;
previously excluded sessions can be reconsidered from an authoritative
workspace in the affected source on its next scan.
An upgrade that corrects exclusion matching reapplies existing rules before
opening the index to search and usage, without reading the original files.

### 12.4 Proving zero network

- CI: entitlement check (§14.4).
- Manual check before each release: watch the app for 30 minutes with Activity Monitor or a network monitor — no connections. In Console, filter `subsystem:com.apple.sandbox.reporting`; there must be no network violations from this app (any violation means some code tried to connect and must be removed).
- 0.1.0 exception: the product owner deferred the 30-minute observation as a release gate. The no-network constraints and entitlements still apply; record the observation as deferred rather than passed.

---

## 13. Performance budgets (NFR)

| ID | Metric | Target |
|---|---|---|
| NFR-1 | Cold start to showing existing data | < 1 s |
| NFR-2 | File write → UI update | ≤ 2 s |
| NFR-3 | First full index | ≥ 50 MB/s of raw logs on Apple silicon; 5 GB of raw logs in < 3 min |
| NFR-4 | Search latency at 1M events | P95 < 150 ms after excluding only §9.1's 150 ms typing debounce. Report full edit-to-result timing too; page changes have no typing debounce. |
| NFR-5 | Switching Token Usage periods | < 100 ms |
| NFR-6 | Memory with 1M events | < 400 MB with the window open; < 150 MB menu-bar only |
| NFR-7 | Idle CPU | < 1% average (no polling when nothing changes) |
| NFR-8 | Database size | ≤ 35% of raw log size (after tool-output truncation) |
| NFR-9 | Opening a session with 50k messages | first screen < 300 ms; 60 fps scrolling (paged from the database) |
| NFR-10 | Recomputing cost for 1M token records after a price change | < 10 s, UI stays usable |

Use `Tools/synthgen` to generate synthetic data for performance tests (§15.3).

---

## 14. Engineering conventions

### 14.1 Repository layout

```
AgentDashboard/
├── AgentDashboard.xcodeproj
├── App/                       # SwiftUI app target: entry, windows, menu bar, settings, onboarding, views
│   ├── AgentDashboard.entitlements
│   └── Resources/             # stop-word lists, secret-masking rules, default context-window table, Localizable.xcstrings
├── Packages/AgentDashKit/
│   ├── Package.swift
│   ├── Sources/ADCore … ADPricing
│   └── Tests/
│       ├── Fixtures/<agent>/  # sanitized or synthetic samples only — never real sessions
│       └── *Tests/
├── pricing/                   # pricing.json, pricing.schema.json, UPDATE_PLAYBOOK.md (§8.5)
├── Tools/
│   ├── fixture-capture/       # local CLI: turns real files into sanitized fixtures
│   ├── synthgen/              # synthetic data for performance tests
│   ├── pricing/               # validate / models-seen / install (§8.5)
│   ├── check-entitlements.sh
│   └── forbid-apis.sh
├── docs/
│   ├── SPEC.md                # this document
│   ├── DECISIONS.md
│   └── FORMATS.md             # observed agent formats, updated as versions change
├── AGENTS.md                  # entry point for coding agents
└── CLAUDE.md                  # one line: @AGENTS.md (so Claude Code loads the same rules)
```

### 14.2 Code conventions

- Swift 6 strict concurrency; no force unwraps or `try!` in parsers.
- Doc comments on public types and functions.
- Dependencies point downward only (§4.2); no cycles.
- All user-facing strings in the String Catalog (§11.12).
- Display times in the user's local time zone.

### 14.3 Commits

One change per commit; reference requirement IDs, e.g. `feat(ADP-CX): count tokens from last_token_usage`. Every parser change ships with fixtures and tests.

### 14.4 CI checks (local scripts; can run in any CI)

1. `check-entitlements.sh`: fail if `codesign -d --entitlements - --xml <App>` contains `network`, or any key not listed in §12.1.
2. `forbid-apis.sh`: grep for the forbidden symbols in SEC-2, SEC-5 and SEC-6.
3. Dependency check: only allow-listed packages in `Package.resolved`.
4. Unit tests and performance tests (with baselines; > 20% regression fails).

M6: when a helper or a permission ships, extend these checks in that same PR.
Check the **exact** expected signed entitlements per artifact; scan both helpers
as well as the App for networking and child processes. Reject Apple Events outside
the App's precise Jump adapter and targets. Exercise a failing case for an
out-of-scope target, permission or API; do not relax the shipped baseline to pass
a spike. On the actual distribution bundle, verify the signature, Team ID
(must match the enclosing App) and Hardened Runtime of `Contents/Helpers/adb-hook`;
an ad-hoc build cannot satisfy BR-1. See §19 for protocol and native acceptance.

---

## 15. Testing and acceptance

### 15.1 Unit tests (required)

- Every adapter: normal session, resumed session, subagents, compaction, malformed lines, unknown records, half-written last line, rewritten file, empty file.
- **Golden token tests:** per adapter, fixtures with hand-computed expected totals covering every "trap" in §5; **results must match exactly**.
- Tokenizer: every case in §9.2.
- Query parser: every example in Appendix B.
- Status inference: boundary values for each status.
- Keywords: stable output on a fixed corpus.
- Secret masking: positive and negative cases per rule.
- Path mapping: longest prefix, trailing slashes, case.
- Pricing: match priority, aliases, effective-date selection, tiers, approximation when cache prices are missing, unpriced models, currency conversion; correct recomputation after a price-table change; `validate` catches duplicate effective dates and match conflicts.
- Environment rules (from EXP-1): sessions in one root land in the right environment.

### 15.2 Fixture capture (required before implementing an adapter)

1. On the developer machine (the user's own Mac), run `Tools/fixture-capture` against real files.
2. The tool sanitizes: replaces all text with placeholder text of the same length, rewrites paths to `/Users/dev/...`, removes secret patterns, keeps structure and numbers.
3. Each fixture gets a `.sanitized` marker file; fixtures without one must not be committed.
4. Record observed format differences in `docs/FORMATS.md`.

### 15.3 Performance tests

`Tools/synthgen` provides a small smoke corpus and a benchmark profile:
4 agents, 2,000 sessions, 1,000,000 raw JSONL records and 5,000,000,000 raw
bytes. Records include headers and usage; bytes exclude the manifest.
Use temporary generated files for §13 and report the formats the App
actually imports. Synthetic Grok samples do not replace real format capture.

### 15.4 UI smoke test (XCUITest)

Launch → onboarding → sessions appear → search a Chinese word → open a session → jump to a match → Projects page → Token Usage → switch periods and metric → open the menu bar panel.

The UI test scheme uses the isolated SyntheticQA bundle. It must reject a
launch without `--synthetic` before constructing the app delegate or loading
preferences and indexes. Verify the signed test artifact's launch guard before
desktop QA. Debug and Release builds contain no preview fixtures and reject
`--synthetic` at the same early point.

Unattended search and navigation smoke tests use the actual search field and
index with prefilled synthetic text and UI controls. Also type and commit a
Chinese query in the Dashboard and menu bar search fields with Apple Pinyin –
Simplified, then verify the indexed result. Use ABC for separate ASCII and
shortcut runs. A dedicated desktop QA runner may select the required enabled
Apple source before a run and restore the original afterward under the
[repository input rules](../AGENTS.md#hard-rules-for-input-development-and-qa).
Keep the source fixed during each run. The App and Xcode test targets cannot
select input sources. See the [input QA matrix](reports/FIXED-INPUT-QA.md).

### 15.5 Release checklist

- [ ] All §14.4 checks pass
- [ ] §15.4 smoke tests pass; real Apple Pinyin search and applicable ABC form and shortcut cases are verified separately
- [ ] Manual zero-network check (§12.4) passes, except where explicitly deferred for 0.1.0
- [ ] On the user's real data for each agent supported by the [release scope](RELEASE-SCOPE.md): session counts and token totals match each CLI's own statistics on spot checks (within 1%; record reasons for differences in FORMATS.md)
- [ ] Sessions remain viewable and searchable after their raw files are deleted
- [ ] Minimum / default / large window screenshots match Figma
- [ ] Light mode works
- [ ] Cost: for each supported agent, 3 sessions hand-priced from the price table match the app
- [ ] The exact final Developer ID ZIP matches the approved revision and digest, passes notarization and distribution checks, and first launch/reopen is verified on a clean account (not run for 0.2.0, recorded as unverified; DEV-163). See [Release verification](RELEASE-VERIFY.md).

---

## 16. Milestones

| Milestone | Scope | Exit criteria |
|---|---|---|
| M0 Skeleton and guardrails | Project, modules, entitlements, CI scripts, migrations, empty window + menu bar; verify the sandbox read exceptions | §14.4 passes; installed agents' default directories are readable (or the fallback works). Report unavailable sources explicitly; the owner-confirmed absent Grok installation is deferred locally (DEV-008). |
| M1 Claude Code + Codex | EXP-1 first; two adapters, full + incremental ingestion, session list, basic detail, Codex environment tagging | Golden tests pass; NFR-2 met; EXP-1 findings in FORMATS.md |
| M2 Copilot + Grok Build + Sources settings | Two adapters, source management, path mappings, environment rules, health panel, onboarding | Golden tests pass; custom-directory sources work |
| M3 Search and insights | Tokenizer, query syntax, snippets, match navigation, Overview tab, Projects page, status inference | NFR-4 met; Chinese search tests pass |
| M4 Token Usage, cost, menu bar | All periods, readouts, chart, table, metric switch, limits; price-table interface and `Tools/pricing`, cost calculation and recomputation; first real `pricing.json` filled from official vendor pages; menu bar panel | NFR-5 and NFR-10 met; matches Figma |
| M5 Polish and release | Responsive rules, archive and retention, masking and exclusions, launch at login, performance tuning, signing and notarization | Every box in §15.5 checked |
| M6 Dynamic Island (after M5) | I0 exploration → I1 Observe → I2 Connected → I3 Respond → I4 Polish | [M6 development gates](DEVELOPMENT_PLAN.md#m6-dynamic-island); §19 evidence on the candidate, per agent/client. No support claim for unverified paths. |

---

## 17. Decision log

**Confirmed by the product owner (2026-11-17):**

| ID | Question | Decision |
|---|---|---|
| D-1 | What are the "separate environments"? | Use the observed storage layout and record fields to distinguish profiles; see EXP-1 (§5.1.1) and FORMATS.md. |
| D-2 | Which agents in v1? | Claude Code, Codex (CLI and desktop app), GitHub Copilot CLI (including the Copilot App), Grok Build. Not Gemini CLI / Antigravity, not Cursor. |
| D-4 | Token accounting | Totals include cache reads and writes. Add cost estimates from vendor list prices; the price table is a static file an agent updates periodically (§8.4–8.5). |
| D-5 | Telemetry | Ignore telemetry; read local session data and open no ports. M6 adds only the opt-in local hook exchange in D-I2; it does not ingest telemetry. |
| D-6 | On-device models | Not used: insights are deterministic and must not depend on on-device AI. |

**M6 decisions confirmed 2026-12-03 (FR-001 v0.3):**

| ID | Decision |
|---|---|
| D-I1 | Respond is opt-in per agent, only after EXP-I2 proves native-prompt fallback on that client/version. |
| D-I2 | Use a private file spool; no sockets, localhost, HTTP hooks or quota APIs. |
| D-I3 | Only the user runs the installer that changes personal hook configuration. The App stays read-only toward agents. |
| D-I4 | Precise Jump is opt-in: Terminal, iTerm2 and Ghostty 1.3+ only, after Automation consent. All other targets stay at app level. |
| D-I5 | Sounds on for approval, question, plan ready, done and failed; session started off. |
| D-I6 | Show count in the collapsed right ear by default. |
| D-I7 | Ship the dashboard first; the island is M6, after M5. |

**Defaults still in effect (no objection raised; can change any time):**

| ID | Question | Default |
|---|---|---|
| D-3 | Keep sessions after agents delete their raw files? | Yes, forever by default; configurable |
| D-7 | Default redline | None; the user sets it per agent; Codex shows real limits first |
| D-8 | Distribution | Developer ID signing + notarization, personal use, not on the App Store |
| D-9 | Cost display currency | USD by default; switchable to currencies with a static rate in the price table (e.g. CNY) |
| D-10 | Copilot cost basis | API-equivalent cost at the underlying model vendor's list price; Copilot's own billing units shown separately |

---

## 18. Prototype adjustments

Figma sync status (2026-11-17): items 1, 2, 4, 5, 6, 7 and 9 are in the prototype. Item 8: cost readout, cost column and 90D / All are drawn; the metric switch is not. Item 3: only the "Overview | Transcript" tabs are drawn; for the Overview content, follow §11.2 and the project page's latest-updates timeline. Items 10 and 11 are not drawn; implement them from this document. The minimum-size Token Usage window already hides the "peak time" column.

**P1 — implement the adjusted design:**

1. Agents are Claude Code, Codex, Copilot CLI and Grok Build: every Gemini CLI in the original prototype becomes Grok Build (keeps blue); Cursor Agent is removed.
2. Sidebar gets a "Projects" entry and the Projects page (§11.3). The session list can group by project.
3. Session detail gets an "Overview" tab: main topics, latest progress, files and commands (§10).
4. Live activity bar drops the process ID and shows "last event N s ago"; the status badge shows its evidence on hover.
5. "Open in Terminal" becomes "Copy Resume Command"; "Reveal Transcript" becomes "Show in Finder". Omit the transcript share control.
6. Detail header shows the full path and environment; archived sessions are marked; the meta grid's Tokens cell becomes "Tokens · Cost".
7. Token page: periods add 90D, All and Custom; subtitle states the exact range; 30D and longer use bars.
8. Token page: readouts are Peak throughput / Total (cache included) / Estimated cost / Limit headroom; metric switch (Tokens / Output only / Cost) and project filter; detail table adds cache hit rate and cost columns and can group by agent / project / model.
9. Menu bar "Today" readout shows estimated cost.
10. Limit headroom shows real Codex limits; "Not set" when no redline is configured.
11. New Settings window (including the Pricing tab, §11.6), first-run onboarding (§11.7), empty and error states (§11.11).

**P2 — can come later:**

12. Search filters shown as tokens in the search field; "Smart Groups" in the sidebar.
13. "Environments" sidebar section when there is more than one (after the Codex environments are confirmed).
14. Clickable active sessions in the menu bar panel; optional local notification when approval is needed.

---

## 19. Dynamic Island (FR-001 v0.3, M6)

The island answers “which session needs me?” without interrupting typing. It
never sends new prompts, runs a shell, exports a transcript or implements an
“always allow” rule. The requirements below describe the next milestone; they
are not a capability report. A missing client, terminal or display is **untested**.

For the first island release, P0 covers shell, Monitor, verified permission
requests, app-level Jump, Done/Failed, core settings and fit (ISL-1–4, 10–15,
20–25, 50–51, 60–61, 70–72, 80–85 and 87). P1 adds alternate readouts,
capture exclusion, questions, Claude plans, precise Jump, sound controls,
local notifications, health and compact ears (ISL-5–6, 30–31, 40–41, 52–55,
62–63, 65, 73–74, 86 and 88). Other agents' plan flows and imported sound packs
are P2 (ISL-42, 64); ISL-56 lists unsupported jumps. Priority never overrides
agent evidence or the user's consent. For 0.2.0, DEV-163 defers ISL-51's
editor folder and ISL-65 local notifications, and records the ISL-87 cases this
test Mac lacks hardware for (14″/16″ notch alignment and their 1512×982 and
1728×1117 sizes) and untested ProMotion refresh rates (NFR-I5).

### 19.1 Installation tiers and user actions

| Tier | What the user gets | Boundary |
|---|---|---|
| Observe (no hooks) | Working, Done and Failed from existing ingest and §10.4; Monitor cards, usage and banners. | No exact terminal or pending request can be inferred. Use Open in Dashboard. No configuration, spool or permission changes. |
| Connected (non-blocking hooks) | Precise events and terminal hints; Jump to the app; a reminder when the user is needed. | Hooks return immediately; the terminal remains responsible for its own prompt. |
| Respond (additional opt-in) | The user can explicitly answer a verified request in the island. | Require verified decision **and fallback** on that agent/client/version. With no proof, do not install a blocking hook. |

An explicit launch of a verified Homebrew Codex CLI build (DEV-160; other
builds start without the reminder) can instead show a six-second local
reminder for a verified native shell prompt. The callback exits without
answering or waiting for the App; the record has no operation text or
decision controls. The app does not infer that a prompt remains open.

**Agent coverage.** Claude Code is targeted for permission, question and plan;
Codex CLI/app for permission; Copilot CLI/app for Connected, with permission
only on a verified surface. Test desktop apps separately: if personal hooks
do not reach an app, it stays Observe-only. Grok Build v1 is at most Connected
with reminders: never install a blocking hook. Its indexing is still deferred
in [the shipped release scope](RELEASE-SCOPE.md). For other agents' questions
and plans, use a reminder and Jump unless EXP-I3 proves a supported answer
path within that tier. No cloud sessions or quota lookups.

When one personal hook file is consumed by multiple clients, do not register
a blocking entry until all reachable consumers pass EXP-I2, or until a verified
registration filter confines it to opted-in, tested clients. A bridge check
after the hook is invoked does not isolate clients at registration time.

**Panel and Monitor (ISL-1–6, ISL-10–15).** Use a borderless, non-activating
panel on all Spaces, also above full-screen windows. Centre equal ears around
the screen's measured notch; on a selected display without a notch use a
floating pill. Only explicit editing of a request text field may take key focus.
Priority: Needs you > Failed > Done (6 s) > Working > Idle (hidden). Working
means a turn in progress (including a silent tool call or a permission
prompt); sessions waiting for a reply or idle Connected sessions stay in the
Monitor but leave the collapsed Island idle, and its count and agent dots
cover working sessions. With Connected permission notices and turn ends
(DEV-156, DEV-157), a session whose notice follows its latest indexed
activity is Needs you until newer indexed activity appears, while the turn
is still live or the notice is under 10 minutes old. Records written within
half a second after a callback count as part of it. A turn end that no later
indexed activity follows ends the turn at once: the card leaves Working, and Done
appears as soon as the index holds the CLI's end-of-turn record rather than
after the silence window. The right
ear defaults to count; alternatives are the indexed Codex 5 h used % and today's
estimated cost, matching the menu readouts. Expand on 0.3 s hover, click or
⌃⌥Space without Accessibility; collapse on Esc or 0.4 s after pointer exit.

One card per live session shows agent, title, project, elapsed time, status,
last prompt, current action and terminal when known. Sort needs-you first, then
running by activity, then waiting for reply. Filter All / Needs you / Running;
scroll after five visible cards. A click jumps when a target is known; ⌘-click
opens the indexed session. Review opens its request. Show running/needs-you
counts, available Codex limits and a footer with Open Dashboard (⌘D), today's
tokens/cost, mute and Settings. Prefer a hook's state for the same agent + session
ID, use inference for gaps, and label unmatched hook sessions “live, not indexed yet”.

**Decisions (ISL-20–25, ISL-30–31, ISL-40–42).** Show the oldest pending
request first, the number queued, agent, project and raw tool name. Show a
masked numbered diff (200 lines then Open in Dashboard), full command and cwd,
or MCP server/tool and formatted arguments (40 lines). The user can Allow,
Deny with optional reason, or Answer in terminal. For a qualified Claude
Write, a separate editor accepts one line of plain text up to 1 KB and sends
it only on explicit denial. Mask recognized secrets before the reason enters
the private spool. Offer Allow for this session
only for a verified matching permission scope. A request opens directly, sounds
once, and remains pending if the view collapses. Its deciding controls
accept only input that began after they were visible for the user's
double-click interval (0.5–1.5 s); a new head, a reopened panel, or a choice
that replaces another in place re-arms, while Answer in terminal is immediate.
Returning to the head after an earlier request leaves the queue does not
replay the sound. Default timeout 60 s (choices
30/60/120); cap it at the agent hook deadline minus 5 s and at the launch
permit's expiry. Changing the setting affects only newly copied Claude launch
commands. Commands copied before this setting was available keep 60 s.

For a verified Claude question, support single/multiple choices, Other text,
multi-step questions, keys 1–9 and Return; compare the resulting transcript to
a terminal answer. Render a 300-line plan natively (including lists, code and
tables; no web view). Show the agent's actual plan choices: explicitly approve
and accept edits in its supported mode, approve and review each edit, or keep
planning with feedback. No default choice is submitted for the user.

**Jump (ISL-50–56).** Record terminal hints at session start. A newer start
without a hint, an end, or a start older than 24 h clears the hint and its
directory. A prompt alone does not establish a terminal or directory. Level 0 activates
the recorded app (if macOS declines or does not confirm it, it opens that running app
through NSWorkspace like a Dock click; DEV-162). A VS Code-family editor is activated
without opening a folder; the folder part of ISL-51 is deferred (DEV-163).
Level 1 is limited to D-I4: select the matching TTY in Terminal or iTerm2;
in Ghostty 1.3+ probe its scripting interface for each jump and match cwd then
title. Apple Terminal requires the recorded PTY generation to match the
live node; a reusable name alone never authorizes tab selection. Offer a
chooser for multiple matches, remembering the selection for that session. Disabled scripting, no match or error → Level 0. Briefly show the
confirmed app without taking focus or intercepting clicks. Include the
tab and split only for a successful precise selection with known positions.
In the keyboard-opened panel, ⇧⌘J jumps to the oldest waiting request if its
active session start identifies the same live CLI generation and a trusted
terminal. If the head is unbound or changes, it does not jump to another
request or answer anything. No tmux/zellij pane selection
or Alacritty window selection. Never guess a split or broaden Automation access.

**Banners, sound and Settings (ISL-60–65, ISL-70–74).** Pause the Done timer
on hover. Show turn summary, changed lines, tokens/cost and a masked last reply
(≤300 characters) when known. On Done, show the recorded terminal and an
app-level Jump if that turn still has a trusted Connected target; otherwise
keep Open in Dashboard. On failure show the error and Jump / Copy resume
command where supported. Synthesize the built-in sounds locally (≤1.5 s);
offer per-event toggles, volume/mute and default suppression when that terminal
is frontmost. A pending approval uses this suppression only when a verified
session start binds the requesting CLI generation to the exact frontmost
terminal process. An unverified binding leaves the sound enabled. Silencing
the first display does not queue a sound for later. With the keyboard-opened
panel shown and its originating app still frontmost, ⇧⌘M toggles Island sounds. Hover and pointer-only expansion
do not bind the chord. Use a local needs-you notification if the island is hidden
(ISL-65; deferred until after 0.2.0, DEV-163).
Sound-pack import is later priority (local manifest + WAV/AIFF ≤2 s; reject
malformed packs). Choose the folder in Island Settings. Example UTF-8 manifest:

```json
{"version":1,"name":"Soft sounds","sounds":{"done":"done.wav","failed":"failed.aiff"}}
```

Use the keys `approval`, `question`, `planReady`, `done`, `failed` and
`started`. Only enabled events in the current tier can play. Omitted events
use built-in sounds. References are file names in the selected local folder,
with no symlinks or subfolders. A valid import is copied into the App container;
changing or deleting the source does not affect it. An invalid replacement
leaves the active pack intact; Settings can restore built-in sounds.

Island settings control displays, expansion, readout, sounds
and response timeout; Respond is off until eligible hooks exist and the user opts in.
Show per-agent hook status, trust/error and config path, with Install, Update,
Repair and Uninstall actions (DEV-161): a system panel grants each needed folder
on first use, a preview lists each hook entry and hook file the action adds or
removes and each helper link an install creates or repairs (not the folders the
installer creates or removes, the helper links the last uninstall removes,
the installer lock file, backups, receipts or status), and nothing is written until the
user confirms, except the empty `~/.agent-dashboard` the user names in a save panel. A translocated App or one on a
read-only volume, such as a mounted disk image, refuses these actions and asks the user to move it to Applications
first (DEV-164). A copy-command alternative remains; a command copied from such a copy still names its helpers there. Read installer status from
the spool and show last event/pending count. Show the verified hook folder when
Connected. Recheck the selected bookmark and directory identity on the explicit
Finder action. The App never runs the installer without confirmation and never
edits other configuration.

### 19.2 Private hook exchange and failure behavior

The agent invokes the signed, zero-network `adb-hook` via stdin. Files under
`~/.agent-dashboard/island/` have explicit producers and consumers:

| Producer | Files | Consumer |
|---|---|---|
| `adb-hook` | Versioned `events/`, `requests/` and `sessions/` (terminal hints) | The App reads these and removes events after consumption. |
| App only | `responses/<request-id>.json` and the heartbeat | The bridge reads the heartbeat, then reads and removes only its matching response. It never refreshes the heartbeat or writes a decision file. |
| The installer only (`adb-hooks`, or the App's in-process installer after a confirmed Settings action) | Installer status record in the spool | Settings reads it; the event bridge never runs the installer. |

Use atomic same-directory rename,
0700 directories and 0600 files. Mask before writing, keep only displayed
fields, truncate previews and reject files over 256 KB. Discard consumed events
and responses; expire stale files after 24 h (launch and hourly). Skip unknown
schema versions and count them in health; ignore unknown fields of a known
version. Log only counts and error codes, including in both helpers.

The explicit Claude launch commands bind one verified tool (Write,
AskUserQuestion, or ExitPlanMode) to one CLI launch; the unselected tools
stay in the CLI.

The installer can also register Codex CLI's non-blocking `SessionStart`,
`UserPromptSubmit`, `Stop` and `Interrupt` in `~/.codex/hooks.json`, appended
after the user's own groups; Codex runs them only after the user trusts them
in its own review (DEV-159). No blocking-capable Codex entry is registered.

The Codex reminder copy command configures one local CLI invocation.
The helper verifies its exact signed process and launch arguments against
the opted-in reader's permit. It publishes only a short-lived notice;
it cannot answer a request and makes no permanent hook or trust entry.
For a supported questionnaire, the helper keeps the original questions in
memory and publishes the masked display copy. The App sends only the
explicitly reviewed positions and eligible Other text. The helper maps those
positions back to the original input in option selection order, with
Other text last as in the CLI. An
unrepresentable or ambiguous questionnaire stays in the CLI.

For ExitPlanMode, the helper binds the CLI configuration root at preparation
and reads only the named plan file in its conventional plans directory.
It publishes a complete masked preview of up to 300 lines, without the
original filename or path. The native formatted reader is available for
browsing; manual approval is enabled only while the full protected plan text
is visible, because Markdown formatting can omit details. It rechecks the original file and directory
identity and contents immediately before delivering a decision. A manual
approval keeps review of subsequent edits; explicit feedback keeps Plan mode.
The pinned client's callback does not report whether it offered Auto, so
other approval modes remain in the native terminal. No action selects a
default or changes personal configuration.

Each explicit path keeps its generated settings and bound launch permit
in `respond-invocations/` inside the same private spool. When the connected App
binds the folder and hourly after that, it examines bounded batches of abandoned
requests, responses, permits and generated settings. It removes only
unchanged files published by these components over 24 hours ago. Legacy,
unmarked, replaced, and edited files are kept; a generated settings file is
also kept while its original launcher generation still exists. A Respond record
that cannot be marked for later cleanup is not published. This cleanup never
touches the client's ordinary settings or changes a decision.

Non-blocking hooks emit no stdout, exit 0 and do not wait for the App. Suppress
duplicate Claude callbacks inherited by Grok. Blocking requires a live heartbeat
(App refreshes every 2 s; absent or older than 5 s means unavailable).
Recheck it while a request is pending; match only the outstanding request's
random 128-bit ID, owner and 0600 response. On quit release pending requests;
on crash, expiry, explicit release, unreadable spool or invalid input return
control to the agent's own native prompt. “No output” is an acceptable release
**only** where EXP-I2 proved the tool stays stopped and the prompt appears.

The helpers ship in the bundle; the user runs `adb-hooks` in Terminal to create
stable links under `~/.agent-dashboard/bin/`. Install only the verified entries
in the selected personal hook files (Claude: `~/.claude/settings.json`; Codex:
`~/.codex/hooks.json`; Copilot/Grok: `~/.copilot/hooks/agent-dashboard.json`
or `~/.grok/hooks/agent-dashboard.json`, respectively). Never touch project
hooks. Provide status, dry-run, exact diff, confirmation, backup and scoped
uninstall. Repeat install must change nothing. Uninstall removes only owned
entries, preserving later user edits; with no intervening edits, the original
config must be restored byte for byte; if the user deleted the backup, uninstall
removes only the owned entries. Status from another copy of the App accepts the
links the last confirmed install published while they still resolve. The
installer reports required agent trust and the remaining restart and connect steps.

### 19.3 Display fit and release evidence

| Case | Required outcome |
|---|---|
| Fit (ISL-80–82, ISL-85) | Compute bounds for the actual display after display/Dock/lid changes. Width ≤ display width − 32 pt (preferred 660 pt monitor/request, 700 plan, 600 done). Height ≤ min(80% of display height, distance from display top to visible-frame bottom − 12 pt). Pin header/filters and actions/footer; only the middle scrolls. Fold queue, hide hints, then scroll down to 4 diff lines, 120 pt plan, 2 options or 2 cards. Below that, show a one-line summary and Open in Dashboard with pinned actions. |
| Compact (ISL-83–84, ISL-86–88) | Below 560 pt width shorten metadata/pills/hints and move scoped allow to the overflow menu. Compact cards below 760 pt display height or when fewer than three full cards fit. Collapse on outside click without answering; support needs-you-only in full screen. Standard/Compact ears are 112/36 pt. The collapsed Compact ears show the activity mark and session count; Standard uses the selected readout. Automatic selection requires EXP-I8. |
| Display matrix (ISL-87, NFR-I7) | Snapshot 1024×640, 1280×800, 1512×982, 1728×1117, external 2560×1440 and lid-closed external-only; Dock bottom/left/auto-hidden, light/dark, English/Simplified Chinese. Check pinned actions without scrolling, nothing off-screen or covered by the Dock, and notch alignment within 2 pt on 14″ and 16″ models. Separate geometry tests from actual hardware evidence. |
| Performance (NFR-I1–I6) | p95 hook event → visible ≤300 ms; click → agent unblocked ≤500 ms; non-blocking bridge exit ≤50 ms. Island idle CPU <0.5%, added memory <30 MB, animations at display refresh rate. Verify uninterrupted terminal input, no duplicate sounds, 30 live sessions and 10 queued requests. |
| Failure and privacy | Exercise App absent, graceful quit mid-request, crash/stale heartbeat, deadline, malformed payload, full disk and deleted spool. Each supported blocking client must visibly prompt with no tool execution. Verify default capture exclusion with a real recording; a window setting alone is not evidence. |

The collapsed Working indicator uses the system animation schedule to fade
between its marks. Reduce Motion keeps the indicator static.

The opt-in full-screen setting leaves collapsed activity and result banners out
of native full-screen Spaces, using AppKit's window collection behavior on
each display. A waiting request is Needs you and still appears there. It preserves the explicitly opened Monitor and activity on
displays showing ordinary Spaces. Existing preferences default to off.

The [M6 development gates](DEVELOPMENT_PLAN.md#m6-dynamic-island) define the
I0 experiments and required evidence before implementing the matching feature.
Use unit tests for state priority, queue/timers, masking, layout, Markdown and
spool boundaries; replay sanitized hook payloads and expected decisions with
a fake agent for integration tests. These checks complement, but cannot replace,
real-client fallback, signed-sandbox and device evidence.

---

## Appendix A: References (format sources, checked November 2026)

- Claude Code session management (official): https://code.claude.com/docs/en/session-management
- Claude Code JSONL structure and token dedupe traps: https://turnlog.dev/claude-code-jsonl/
- Claude Code transcript location and 30-day cleanup: https://promptconduit.dev/blog/claude-code-transcripts-location
- Codex rollout format, token_count and rate_limits: https://tokenuse.app/docs/development/tools/codex/
- Codex parser notes: https://github.com/crispierry/codex-log-viewer/blob/main/docs/parser-schema-notes.md
- Codex profiles and CODEX_HOME (multiple environments): https://continuumcode.ai/guides/codex-config/
- Codex profile file structure: https://codexinsider.com/config/profiles/
- Grok Build sessions (official): https://docs.x.ai/build/features/sessions
- Grok Build session storage layout (mirror of the grok-build source docs): https://github.com/open-grok/open-grok/blob/main/crates/codegen/xai-grok-pager/docs/user-guide/17-sessions.md
- Copilot CLI configuration directory (official): https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference
- Copilot CLI usage counting rules: https://usekibble.com/blog/where-github-copilot-keeps-its-usage-logs
- Copilot CLI / App session analysis (usage_record): https://copilot-session-usage.readthedocs.io/en/stable/how-to/copilot-cli-provider.html
- Accessing files from the macOS App Sandbox (official): https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox
- App Sandbox temporary exception entitlements (official): https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html

## Appendix B: Search syntax

| Syntax | Meaning | Example |
|---|---|---|
| plain text | Full-text match (Chinese by bigrams, English by words and identifier parts) | `登录 middleware` |
| `"…"` | Exact phrase | `"refresh token"` |
| `-term` | Exclude | `auth -test` |
| `A OR B` | Either | `redis OR memcached` |
| `agent:` | claude / codex / copilot / grok | `agent:codex` |
| `project:` | Project name (prefix match) | `project:payments` |
| `dir:` | Path prefix | `dir:~/code/api` |
| `env:` | Environment label | `env:work` |
| `status:` | running / waiting / completed / failed | `status:waiting` |
| `role:` | user / assistant / tool | `role:user refactor` |
| `tool:` | Tool name | `tool:Bash docker` |
| `file:` | Touched file (substring) | `file:auth.ts` |
| `model:` | Model name (substring) | `model:opus` |
| `after:` / `before:` | Date (local time zone) | `after:2026-11-01` |
| `in:` | Recent window | `in:7d`, `in:24h` |

## Appendix C: Resume command templates

| Agent | Template |
|---|---|
| Claude Code | `cd "<cwd>" && claude --resume <sessionId>` |
| Codex | `cd "<cwd>" && codex resume <id>` |
| Grok Build | Deferred pending local adapter and CLI verification (DEV-008). |
| Copilot CLI | `cd "<cwd>" && copilot --resume <sessionId>` |

`<cwd>` is the host path after path mapping. Shell-quote each substituted argument as needed. For any non-default source or non-Local environment, prepend a fixed comment reminding the user to use the same environment and agent configuration. Do not start a shell or agent. Verify each CLI's resume flags against its local `--help` output during M1/M2.
