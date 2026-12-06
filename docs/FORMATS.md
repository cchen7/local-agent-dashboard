# Observed formats

## Evidence boundary

The public notes describe record shapes and accounting rules. Local capture paths, launcher configuration, model inventories, session identifiers and raw transcripts are not needed to implement an adapter and are not included here. Checked-in parser tests use synthetic data.

## Codex environments (EXP-1)

- The CLI and desktop app can write to one root. Treat separate roots as separate sources; when profiles share a root, label records using explicitly configured environment rules.
- Modern rollouts start with `session_meta`. Older first records were observed with `id,timestamp` (sometimes also a null `instructions`) and no `type`. Do not silently treat these as supported modern rollouts.
- Ordinary JSONL and compressed `.jsonl.zst` files were observed in both the source and archive layout. Compressed envelopes can include `ordinal` alongside `type,timestamp,payload`. Tolerate unknown fields. This evidence is why the package includes a bounded, vendored zstd decoder.
- `session_meta.originator` and `source` identify an entry point; `source` can also be a structured subagent object with `thread_spawn` or `other`. Neither field identifies an account or backend. `model_provider` may be missing, and a resumed session can retain an old provider label even if its launcher has changed.
- `turn_context.model` identifies the recorded model. Counts of turn-context records are neither token totals nor distinct session counts. Do not infer model routing or credentials from these fields.

## Claude Code parser contract

The checked-in Claude Code tests use wholly synthetic project transcripts,
child transcripts, and prompt history drawn from the contract in SPEC §5.4.
The public [Claude Code CLI reference](https://code.claude.com/docs/en/cli-reference)
describes resume, and [Agent SDK cost tracking](https://code.claude.com/docs/en/agent-sdk/cost-tracking)
describes cumulative output usage and cache token fields. Public
[history examples](https://github.com/anthropics/claude-code/issues/19995)
show the prompt, workspace and timestamp fields. Local capture checks stay
outside the repository; no captured bytes or account details are part of
these tests. Capture preserves the public `display` field name and masks its
value just like other prompt text.

For primary transcripts, the filename identifies the file's session and a
valid record `sessionId` identifies the owner of its events and usage. Copied
rows cannot replace either session's workspace. A nested subagent's session ID
can identify its parent, so subagent rows stay in their child session.
Response fragments can advance a globally deduplicated output count only for
the same input/cache basis. Prompt history is kept separate from transcripts.

Assistant records can share a producer `message.id` across JSONL lines
with distinct record UUIDs (§5.4). Text events preserve that ID separately
from the event dedupe key; token accounting continues to use its existing
message ID rules. Normalized text blocks share the physical record's sequence and key stem
(`claude:event:<record identity>:`); the final numeric component orders the
blocks. The Overview rejoins assistant text across records when the ID is
available, or within one physical record otherwise, before masking and
excerpting it. Public v5 replays v3 and v4 file checkpoints. The integrated
v7 also replays locally indexed v6 files for this repair. A retained
resume copy can backfill a missing ID on a matching assistant record UUID
for the same owner, even if the original file is no longer present. The
backfill leaves the stored text, order, event keys and token accounting intact.

For inherited transcript display, parser v11 records references only from
complete Claude primary rows with a recorded owner different from the file UUID
and a valid producer event UUID. The destination's physical record/block order
is separate from the original's event sequence. In an ordinary sanitized local
primary file, 680 of 1,616 rows had both valid UUID fields. The bounded
52-file sample did not contain a matched resume copy. Copy cases use synthetic
fixtures for the SPEC §5.4 contract. A filename, parent hint or timestamp alone
does not identify copied content, and subagent linkage is not inheritance.

Codex context samples use cache-inclusive `last_token_usage.input_tokens`
and `info.model_context_window` for the sampled model. A subsequent
different model starts with no inherited capacity. Claude context samples
sum fresh input, cache reads and cache creation from the assistant usage
record; its capacity comes from a local model rule when available.
These measurements do not replace token-event accounting or dedupe.

Copilot session records are read from `session-state/<session-id>/events.jsonl`.
The normalized stream keeps typed turn/shutdown evidence and uses
`user.message.data.content`, never `transformedContent`. Per-model
`modelMetrics.<model>.usage` snapshots retain their file position; the
app-owned store subtracts earlier exact calls to avoid double counting.
Per-call and child-event accounting are covered by synthetic fixtures.
Observed `session.usage_record` events can put the explicit model in
`data.usage.model` with no model at the event-data level. Parser v5
reads that field before falling back to session metadata. Replaying a
v4 file fills previously skipped calls; earlier native checkpoints
continue to supply only the usage not already represented by calls.
Parser v6 retains valid parent-call counters as unpriced when neither the
event nor the session supplies a model. A sanitized local capture confirmed
the nested numeric usage shape with a model; the bounded recent-file pass
did not locate a model-less parent call. The missing-model, replay and
later-checkpoint cases use synthetic variations of that envelope. Parser
v7 replays older checkpoints. After subtracting named calls and previously
covered anonymous calls, the store counts a model-less call only once when
exactly one model's cumulative remainder covers all its counters. Later
covering checkpoints can reconcile an earlier partial sample. The call
stays unpriced at its original time; ambiguous coverage does not set a
model. During verified v5/v6 prefix replay, only the matching old unknown
stub is removed after decoding the same call successfully. Parser v8 also
replays v7 files: a candidate model's remaining usage excludes checkpoint
volume credited before the call's file position. After reserving a unique
match, retry pending calls against the smaller remainder. With parser v9,
an unchanged v8 source also replays. The store can subtract an entire batch
when its components exactly match the models' free counters and there is a
complete allocation of whole calls after accounting for earlier snapshots.
The allocation is only a coverage check; calls still have no model or price.
If the limited search cannot prove coverage, keep the separate counts.
Event-backed Copilot workspaces expose the native title as top-level
`name`, with an optional top-level `summary`. The observed strings used
plain scalars, single or double quotes, and literal `|-` blocks. The
sanitized title fixtures keep only those shapes; every value is replaced
with fixed synthetic text. This is a small scalar subset, not arbitrary YAML
or optional metadata DB support. Prefer a usable `name` over the summary.

A native `workspace.yaml` updated timestamp does not establish that a
supported event stream is present. The default source can retain workspace
metadata, plan files and auxiliary directories without `events.jsonl`.
Count those as workspace-only in native comparisons. Do not infer a
transcript, tokens or an App-importable event log from the sidecar.

A stable read-only copy of Copilot's `session-store.db` can expose
`assistant_usage_events` for independent numeric comparisons. Its
coverage is not identical to the supported JSONL streams: an overlapping
session can have additional accounting records only in the database.
Compare the same time window and session identities without treating
database-only activity as an event that the JSONL adapter imported.

Claude parser v5 also records a typed turn-end hint on assistant text
when `message.stop_reason` is `end_turn`. A turn end does not end the
session. An absent stop reason is ordinary assistant activity.

Tool results can contain a string or an array of text blocks. Field order
is not assumed: `tool_use_id`, `is_error` and the outer record identity can
appear after the large body. Oversized records can retain a tool-result
preview of at most 2 KiB across all text blocks via bounded reads of the
same line. Unrelated payload fields do not consume this preview budget. A v2
overflow that lost the JSON envelope wrote an empty marker keyed by source,
relative file path and physical sequence. In-place v3 replay reconciles that
marker when it recovers the same line.

## Local Codex port

Ordinary and compressed captures were sanitized before comparison; privately
derived details remain in the local format report. The local adapter keeps
session metadata, turn model and last-usage counters, and treats compressed
files as immutable. A session can have usage and task events without usable
transcript messages in that channel. The local writer therefore chooses a
transcript based on usable text and supersedes fallback content transactionally.
Only sanitized format notes and synthetic fixtures are tracked. Raw
captures and detailed native accounting evidence stay local.

The native Codex `session_index.jsonl` can repeat an `id` and includes
`updated_at`; it is not a start-time or token-usage ledger. For a
fixed-window inventory check, deduplicate native IDs and check that the
supported rollout headers resolve those same IDs. Matching a header
does not prove that the whole file was imported or that its usage totals
match. Do not compare a native updated-session count with a count of
sessions having token events in the window.

## Scope of native accounting verification

Claude Code's `stats-cache.json` can contain dated `dailyActivity`
and `dailyModelTokens`, plus aggregate session/model counters. A cache
whose coverage ends before the audit window is unavailable as a reference
for that window; its missing days do not mean zero sessions or zero usage.
Distinct session counts, cache-inclusive token sums, and priced-record
coverage are separate checks. A native Copilot shutdown total used by
the fallback importer is a consistency reference, not an independent
CLI-wide accounting ledger.

In the 0.1.0 fixed-window spot check, the Codex itemized usage sum was
within 1% of the native cumulative delta. The remaining differences came
from rollouts whose first cumulative balance already exceeded their first
itemized record. The importer keeps the itemized usage and does not assign
that unexplained opening balance to the window.

For Claude Code, one live session was compared with the CLI's own `/cost`
report taken at the same moment. Applying the SPEC §5.4 rules to a frozen copy
of the session's on-disk records reproduced the app's totals exactly for every
token component. The report's main-thread prompt-cache line gave the same
request count as the records' main-thread responses, and its 28% cache share
agreed with the records' 28.2% (cache reads as a share of all input tokens).
The report's line for the session's model also covers subagent requests. There,
output was within 0.4% of the records, but fresh input was about 10% higher,
cache reads 13% higher and cache writes 10% higher. The report also listed
requests from other models that no record contains. The likely cause is
requests the CLI makes without writing them to the session's records; this is
an unverified inference. The app reproduces every on-disk record, so the
difference does not come from how it counts them. For 0.1.x, the input and
cache differences, which exceed the §15.5 1% tolerance, are recorded here as a
known difference. Session counts were not compared: the CLI's statistics cache
does not cover this window.

For the six overlapping Copilot samples, the app totals matched the native
reference. Where raw SQLite rows disagreed, the CLI's own cumulative accounting
snapshots corroborated the event stream, including the cache components. Do not
deduplicate arbitrary calls merely because they have similar timestamps or
counter values.

## Source access and scope

The sandboxed app can verify access to local Claude Code, Codex and Copilot CLI
directories without opening session content. A successful directory check is
not evidence that a transcript was indexed or that its accounting matches.
Grok Build format capture and adapter acceptance are deferred.

## Optional Claude thinking blocks

A bounded schema-only inventory found `message.content[].type = thinking` in
Claude Code project JSONL and subagent files. The sampled `thinking` text was
empty. A real sanitized capture preserved the empty string and its record
shape; no sample content was retained in this repository. Nonempty, oversized,
and opaque cases are exercised with synthetic fixtures. The adapter accepts
only a complete nonempty text field in a Claude assistant thinking block.
Signatures and opaque/redacted data are ignored. The sampled Codex and Copilot
files did not provide a verified nonempty counterpart for this feature.

## Tool output archive evidence

Sanitized samples confirmed Claude string/text-block-array tool results, Codex
output arrays containing `input_text` strings, and longer Copilot result
content strings. A separate schema-only check found Claude persisted-output
markers naming a same-session `tool-results` text file. No raw paths or text
were retained here. The archive and source-view paths use these shapes. The
source reader derives only a validated filename inside the verified session's
sidecar directory; it never opens the path printed in the record.

## Tool input lookup

Private read-only fixture capture on 2026-11-22 confirmed Claude
`message.content[].tool_use.input` objects, Codex function-call argument strings,
and Copilot tool-start argument objects. Committed checks use synthetic fixtures
only. Claude parser v9 records an address for the argument object rather than
using command/path text as the full input. Codex v5 and Copilot v3 record an
address when clipping arguments. Their existing preview and event keys are
unchanged. An authorized replay adds addresses to older live records; it cannot
restore argument bodies from deleted originals.

## Structured file and command evidence

Private sanitized captures on 2026-11-22 confirmed Claude Bash command strings,
Read/Write/Edit file paths, Edit before/after strings, block-level tool result
IDs and booleans, and numeric completion duration in some single-result
envelopes. Copilot captures confirmed Bash command and View/Edit path fields
and tool completion IDs with explicit success booleans. Prior Codex sanitized
captures verified the string argument envelope; specific exec/patch and
completion variants here follow SPEC §5.5 and synthetic replay tests rather than
a fresh positive live sample. No missing duration or exit code is inferred.

Claude parser 10, Codex 6 and Copilot 4 add bounded action fields without changing
the original transcript keys or token arithmetic. The next authorized replay
fills these summaries for old live sources. Matching Claude resume copies and
immutable Copilot records can fill missing evidence without replacing the text.

## Island lifecycle spool (local protocol v1)

Terminal and directory evidence originates in a validated `session_start`
record. Claude Code callbacks also produce `notify_permission` (a
`Notification` whose `notification_type` is `permission_prompt`),
`turn_stop` (`Stop`) and `turn_fail` (`StopFailure`); Copilot CLI produces
`notify_permission` (`notification` with the same type) and `turn_stop`
(`agentStop`). These carry only the session ID and time; other notification
types are ignored. Only start and end are lifecycle boundaries. Copilot's
`sessionStart` follows the session's first prompt by about 20 ms; a Copilot
journal whose latest record is a start also keeps the newest earlier
non-start record unless an end follows it, and the App treats a start no
more than 5 s after a prompt, with no end between them, as that prompt's
turn. An App older than these records counts them as skipped hook records. The snapshot replays the latest start/end and the
latest activity (prompt, notice or turn end) when it follows that boundary. Each keeps its own timestamp. The App ignores copied
terminal fields in prompt records from older helpers; those fields did not
establish a new lifecycle or extend the start's 24-hour validity. If distinct
starts share the latest boundary's millisecond, retain two of them in the
snapshot; the App treats their order as unknown.

For iTerm2, the App can derive a stable session GUID from the existing
`iterm_session_id` and `terminal_session_id` fields of a start. The
two values must agree and have the observed `w…t…p…:GUID` form; the
position prefix is not an identity. The precise matcher requires both
the native GUID and the unique recorded TTY. Records that omit the
tmux flag, carry a tmux pane, or report a tmux environment stay at
application level, as do bare Apple Terminal TTY names.
This keeps the v1 records unchanged and does not enable a driver.

For non-blocking callbacks the helper publishes the recovery and queue
copies before maintenance. It checks at most 16 journal entries per
callback for superseded records. A backlog can be cleaned across multiple
calls; the App still reads the complete journal when recovering state and
keeps the existing 24-hour pruning.

### M6 capability evidence (I0)

This table describes the merged implementation and the scope of its
qualification runs. It is not a list of features verified on a clean
installation or included in a published release.
A supported parser or registration is not proof that a particular
desktop client invokes it. A synthetic callback or chooser test is not
proof that a real agent waits for an answer or that a terminal accepts
Automation from the ordinary App. See the [M6 gates](DEVELOPMENT_PLAN.md#m6-dynamic-island).

| Experiment | Verified scope and disposition |
|---|---|
| EXP-I1 · Callback and session fields | The [Connected report](reports/M6-CONNECTED.md) limits shared registration to non-blocking lifecycle callbacks (six for Claude Code, five for Copilot CLI, four for Codex CLI). The merged contract uses `SessionStart`, `UserPromptSubmit`, `SessionEnd`, `Notification` (permission prompts only), `Stop`, `StopFailure` and `session_id` for Claude Code; the [Claude lifecycle report](reports/M6-CLAUDE-LIFECYCLE-EVENTS.md) records their observed order on CLI 2.1.337, including that choosing No or pressing Escape produces no later callback. Copilot CLI uses `sessionStart`, `userPromptSubmitted`, `sessionEnd`, `notification` (permission prompts only), `agentStop` and `sessionId`; the [Copilot lifecycle report](reports/M6-COPILOT-LIFECYCLE-EVENTS.md) records CLI 1.0.89, including its start after the first prompt and that cancelling produces no later callback. Codex CLI uses `SessionStart`, `UserPromptSubmit`, `Stop`, `Interrupt` and `session_id` in `~/.codex/hooks.json`, trusted in Codex's own review; the [Codex lifecycle report](reports/M6-CODEX-LIFECYCLE-EVENTS.md) records CLI 0.174.0. The bridge validates and normalizes these fields to start, prompt, end, permission notice, turn stop and turn failure; Codex `Interrupt` is a turn stop. [PR #52](https://github.com/cchen7/local-agent-dashboard/pull/52) exercised the helper subprocesses on disposable profiles and the signed App with synthetic events. A separate packaged Respond path qualifies only the scoped Claude callbacks described below. |
| EXP-I2 · Safe release back to the client | The [attached-terminal test of Claude Code CLI 2.1.337](reports/M6-CLAUDE-CLI-PERMISSION-FALLBACK.md) verified that empty output, no-decision JSON and timeout left the native Write prompt without execution. The packaged runs below extend that evidence to explicit single-session Claude launches. A separate [Codex CLI 0.173.0 run](reports/M6-CODEX-CLI-PERMISSION-FALLBACK.md) verified native shell confirmation with no execution on the same fallback conditions, plus one-time launch isolation. It did not qualify packaged Codex Respond, a desktop client, shared registration or an actual provider. |
| EXP-I3 · Other agents' questions or plans | No supported answer round trip has been verified. Keep such decisions in the native client; the Island cannot grant or answer them. |
| EXP-I4 · Signed sandbox and consent | PR #52 verified explicit folder selection, bookmark restore, and rejection of a replaced directory in the signed SyntheticQA App. The distribution helper signature check was a separate run. This qualifies the selected-spool path; the ordinary App has no Apple Events grant or precise Jump qualification. |
| EXP-I5 · Callback consumers and registration scope | The [Claude CLI 2.1.337 test](reports/M6-CLAUDE-INVOCATION-SCOPE.md) observed an explicit `--settings` permission hook only in the opted-in process, while concurrent non-opted and restarted CLIs consumed the same disposable user settings and stayed at their native prompts. This does not qualify a blocking entry in shared settings. Desktop hook delivery remains unqualified; see the bundled backend discovery below. |
| EXP-I6 · Terminal selection | PR #52 verified app-level activation of the originally recorded Ghostty process and rejection of a later process of the same bundle. [PR #54](https://github.com/cchen7/local-agent-dashboard/pull/54) verified chooser behavior in SyntheticQA. [PR #108](https://github.com/cchen7/local-agent-dashboard/pull/108) used synthetic session associations to verify the queue-head shortcut's app-level handoff to real isolated Terminal and iTerm2 processes. In [PR #107](https://github.com/cchen7/local-agent-dashboard/pull/107) the Apple Terminal identity check rejected same-name PTY reuse in a kernel probe; native Apple Terminal tab selection remains unverified. A separate [signed iTerm2 QA host](reports/M6-ITERM-QUALIFICATION.md) verified native tab and split selection on 3.7.9. The ordinary App has not qualified precise selection or denied-consent fallback for Ghostty, Terminal or iTerm2. The [editor URL boundary test](reports/M6-EDITOR-URL-BOUNDARY.md) shows why a folder URL cannot be used as verified-instance activation. |
| EXP-I7 · Local Claude limit sample | The bounded on-disk check below found no matching record. Claude rate limits remain unqualified for display. The separate Codex `token_count.payload.rate_limits` decoder does not establish a Claude counterpart. No usage API is called. |
| EXP-I8 · Automatic crowded-menu detection (optional) | Unqualified. Standard and Compact ears remain manual choices; do not request Screen Recording access to infer menu crowding. |

| Surface | Available in the merged implementation |
|---|---|
| Claude Code CLI | Observe and Connected from supported local logs and lifecycle callbacks. Packaged, default-off review for Write, supported questions and manual plan approval or plan feedback is limited to explicit, tool-specific CLI 2.1.337 launches. No Island grant of Plan Auto. |
| GitHub Copilot CLI | Observe from supported local logs; Connected when installed lifecycle callbacks reach the explicitly selected spool. No Island decisions. |
| Codex CLI/app | Observe from supported local logs; Connected (start, prompt, turn end, interruption) when installed lifecycle callbacks in `~/.codex/hooks.json` reach the selected spool (DEV-159). An explicit launch of a verified Homebrew Codex CLI build (0.173.0, 0.174.0; DEV-160) can show a read-only shell reminder in the Island; other builds start without it. No shared permission registration, Codex desktop reminder or Codex Respond decisions. |
| GitHub Copilot desktop | No independently qualified Island hook surface. Observe only where supported local records reach the index. |
| Grok Build | No managed Island hook registration. Indexing stays deferred under the [release scope](RELEASE-SCOPE.md). |
| Currently recorded terminal or editor | App-level activation only, after validating bundle ID, PID and creation time. If macOS declines it or does not confirm it, Jump opens the running app through NSWorkspace like a Dock click, which can start the app again if it quits in that instant (DEV-162). No folder URL, guessed tab, or inner tmux/zellij pane selection. |

To change an unqualified row, record the exact client or terminal build and
the tested surface, retain sanitized success and failure evidence, and pass
the applicable [SPEC §19](SPEC.md#19-dynamic-island-fr-001-v03-m6) gate.
The [capture comparison](reports/M6-CAPTURE.md) qualifies only its scoped
app-filtered recording and controlled display-source stream, not every
recorder or the entire display matrix.

### Qualified packaged Claude decisions

These runs used a signed isolated App, the pinned Claude Code CLI 2.1.337,
disposable session data and predefined loopback replies. The shared installer
still registers lifecycle callbacks only. A review command uses private
settings and a single-launch permit tied to the selected spool and reader.
No App or helper runs that command on the user's behalf.

| Path | Evidence and boundary |
|---|---|
| Write | The [packaged Write report](reports/M6-PACKAGED-WRITE-RESPOND.md) covers an explicit decision, isolation of a copied settings file and native fallback. [PR #104](https://github.com/cchen7/local-agent-dashboard/pull/104) adds packaged fault and ownership-checked retention cases, including real disk-full and expiry. [PR #110](https://github.com/cchen7/local-agent-dashboard/pull/110) verifies optional masked denial reasons, retaining the native path when the draft is not submitted. |
| Questions | [PR #105](https://github.com/cchen7/local-agent-dashboard/pull/105) verifies explicitly submitted answers on the supported Claude questionnaire shapes and lack of a tool result on fallback. Preview-driven or otherwise unrepresentable answers stay in the terminal. |
| Plans | [PR #106](https://github.com/cchen7/local-agent-dashboard/pull/106) verifies manual approval and feedback on private plan files, including separate confirmation of a later Write and fallback on expired or invalid input. The pinned hook does not expose a trustworthy Auto capability, so direct Island Auto stays unavailable. |
| Timing | [PR #109](https://github.com/cchen7/local-agent-dashboard/pull/109) verifies all three configured deadlines, unchanged timing in old commands and active requests, and native fallback with no execution after expiry. |
| Queue | The [packaged queue report](reports/M6-PACKAGED-QUEUE.md) verifies ten concurrently waiting CLI clients with 30 representative Monitor sessions, one explicit head decision, and nine native fallbacks without an answer. |

These are CLI and signed-fixture results. A real provider, clean-account
first launch, shared blocking registration, other clients, direct Plan Auto
and distribution remain separately gated.

### Codex CLI reminder

The pinned `PermissionRequest` Bash hook exposes a command string but can
omit the actual interpreter and authority behind the native approval.
Identical tool inputs in the callback were observed for different shell
interpreters.
The App therefore shows only a transient reminder for an explicitly
prepared, signature-verified CLI session, using version 7 as a notice
type. The record carries no command, directory or reason. No response
action is accepted for version 7, and all decisions stay in Codex.
The notice is kept in one ownership-checked slot under the private
`codex-notices` folder, apart from the Claude request inventory.

The private Claude launch settings generated by `adb-hooks` now pair a
tool-specific bound `PermissionRequest` command with a version 4 launch
permit. The permit records the selected review duration, exact settings
bytes by digest and file identity. The corresponding hook timeout is
45, 75 or 135 seconds. Older permits (v1–3) use the original callback
entry and retain their 60-second review and 75-second hook.

The qualified Write hook uses the existing optional `reason` field on a
private denial response. Nonempty reasons contain one line of plain text,
at most 1,024 UTF-8 bytes before and after masking. The pinned Claude CLI
receives the protected reason in the `PermissionRequest` denial's `message`;
a response with no reason retains the standard denial message.

### EXP-I5 · Bundled backend discovery

The installed `com.openai.codex` desktop bundle, version 26.1120.50957,
contained backend 0.171.0-alpha.13.2. In an isolated offline stdio test,
that backend listed `SessionStart` and `UserPromptSubmit` from a
disposable personal `hooks.json` as untrusted. Neither an absent file
nor the same file with the profile's hooks feature off returned entries.
No fixture receipt was observed after empty-thread creation, including
the bounded trial that trusted only the inert SessionStart fixture.
No desktop UI or model turn was started.

The GitHub Copilot desktop 1.6.2 package declares SDK extension callbacks
such as `onSessionStart`; it was not run to test personal CLI hook files.
Do not treat a disposable profile's feature switch as a verified
per-client filter for a shared registration. Connected or Respond on
the desktop still requires actual delivery evidence for that surface.

### EXP-I7 · Bounded on-disk sample

On one host, a read-only check with networking disabled inspected up to the
last 128 KiB of each of 32 recent primary Claude project JSONL files
(1,482 complete JSON objects) plus the local `stats-cache.json`. It found no
`rate_limit_event` or recognized limit field in the checked record, usage
and typed payload fields. It retained only schema and aggregate counts.
None of the sampled rows was stamped with the installed CLI version
(2.1.336), so this is not coverage of that version or of other files and
profiles.

The official [status line input](https://code.claude.com/docs/en/statusline)
and [Agent SDK events](https://code.claude.com/docs/en/agent-sdk/python#ratelimitevent)
describe live metadata. Those interfaces do not establish that the same
fields are saved in the project transcripts or the stats cache.

### Claude Code 2.1.337 scoped question exchange (ISL-30)

The pinned CLI advertises AskUserQuestion with one to four questions,
two to four options each, a header, a question, Boolean multiSelect and
option label and description. It also advertises an optional option preview
and top-level metadata, answers and annotations. The initial ordinary App
path accepts the verified plain question shape and leaves preview, annotated
or unrecognized inputs in the native questionnaire.

An explicit hook response retains the original questions and uses an answers
map keyed by the original question strings. The native CLI can return multiple
labels joined with a comma and space in selection order, followed by any
Other text, even when the user entered it first. The
private App request (v5) contains only the protected display data. Its reply
contains positions and an explicit Other value, bound to the same live reader
and tool-specific launch permit.

### Claude Code 2.1.337 scoped plan exchange (ISL-40)

With the default plan directory and a separate CLAUDE_CONFIG_DIR, the pinned
CLI used the plans child of that config directory. In plan mode,
PermissionRequest for ExitPlanMode carried tool_input.plan and
tool_input.planFilePath. The callback exposed no permission suggestions or
effective approval menu, even when the native Auto option had been removed.
A generated plan launch starts in plan mode, accepts only the conventional
plans directory of its bound configuration root, and uses mailbox version 6.

An explicit manual approval returns the original tool_input and one session
mode update to default. Feedback is an explicit deny with the user's text,
which keeps Plan mode; a terminal reply emits no decision. Neither plan
review nor either decision writes the source file or shared agent config.

### Apple Terminal SessionStart PTY identity (ISL-52)

The optional PTY generation in the v1 terminal hint carries the devfs
filesystem device, terminal device and node inode, read as metadata without
opening the endpoint. It is accepted only with an Apple Terminal process
identity, an exact PTY path and no tmux. A matching name and device number
alone do not distinguish a closed endpoint from a newly allocated one.

The pinned Claude Code 2.1.337 SessionStart hook runs detached even when the
CLI itself has a controlling PTY. When the current helper cannot establish that
identity from its own terminal, it can read the controlling device of the
verified immediate pinned CLI caller. It never uses an earlier shell's
terminal or a terminal name supplied by the payload.

### Waiting Jump process link (ISL-55)

A v1 lifecycle SessionStart with verified terminal ancestry may carry
source_process, the kernel PID and start stamp of the immediate agent
caller. Scoped Respond requests v4–v6 include the verified launch process
as sourceProcess. The two optional fields allow a strictly older live
start to be matched to the head request's CLI generation; a missing field
never substitutes another session or invalidates older approval records.
