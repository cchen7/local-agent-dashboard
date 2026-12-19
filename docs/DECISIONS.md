# Implementation decisions

SPEC §17 remains the source for confirmed product decisions D-1…D-10. The entries
below record development decisions and explicitly approved clarifications.

## DEV-001 — Worktrees and ownership (2026-11-17)

Keep the main checkout on `main` for coordination/review. Each coding task gets a
separate branch and linked worktree under ignored `.worktrees/`. The coordinator owns EXP-1 and merges reviewed PRs.
No global config, runtime installation or automatic worktree cleanup is authorized.

## DEV-002 — Status precedence (owner approved 2026-11-17)

SPEC §10.4 originally let `running` win over a pending tool's >15-second waiting
condition. The owner approved: error → explicit session end → waiting for input →
running. Inferred pending-tool approval is labeled "possibly needs approval";
file silence is not proof of an approval request. Old terminal events cannot
override later resumed activity. The corrected rules are in SPEC §10.4.

## DEV-003 — Initial missing full Xcode (resolved 2026-11-17)

At bootstrap only Command Line Tools was selected. The owner subsequently installed
Xcode 27.2; actual build, signed access and UI evidence is recorded in the M0 report.
Command-local `DEVELOPER_DIR` selects it without changing the global selection.

## DEV-004 — Store owns FTS registration (2026-11-17)

The `agentdash` tokenizer is referenced by M0's schema, while ADSearch depends on
ADStore. Keep GRDB registration in ADStore and any shared pure splitting in ADCore,
so migrations can run without a dependency cycle. M3 still owns the full search
syntax, ranking, snippets and UI. The required CJK behavior is not weakened.

## DEV-005 — Standard Codex workers (2026-11-17)

A model override can inherit its parent's provider. Workers should verify the
configured provider and model in their assigned worktree. Keep provider names,
routing configuration, authorizations and private evidence in local handoffs.

## DEV-006 — M0 storage baseline (2026-11-17)

Pin the already-approved GRDB.swift dependency exactly to 7.11.1, revision
`b83108d10f42680d78f23fe4d4d80fc88dab3212`; keep the package and Xcode lockfiles
identical. The v1 migration adds `source_files.last_seq` and `previous_ts` so file
ordering and timestamp inheritance survive an incremental restart (ADP-2/5).
These fields are now included in SPEC §6.3. Same-session dedupe conflicts update
the existing row; copied events/tokens keep their first session owner instead of
moving old history to a resumed session. Full inheritance display and aggregate
maintenance remain later milestone work.

## DEV-007 — Local Xcode validation signing (2026-11-17)

The owner installed and initialized Xcode 27.2. Use command-local `DEVELOPER_DIR`
to select it; no global developer-directory change is needed. For local M0 checks,
build with ad-hoc signing, then explicitly sign the App with the frozen entitlement
plist and `--options runtime`, and inspect the actual signature. Xcode otherwise
omits Hardened Runtime for ad-hoc builds and testing builds add test entitlements.
App Debug uses `ENABLE_DEBUG_DYLIB=NO`: the separate debug dylib was rejected by
library validation in a real launch. No library-validation exception is added.
`LM_SKIP_METADATA_EXTRACTION=YES`, verified on Xcode 27.2, skips unused AppIntents
metadata work without adding a framework or broadly suppressing warnings.
Developer ID distribution/notarization remains the separate D-8/M5 requirement.

## DEV-008 — Grok unavailable on this Mac (owner confirmed 2026-11-17)

The owner confirmed Grok is not installed and asked to ignore it for now. Treat its
missing default root as an unavailable source, not a permission failure; it does
not block the current local M0 access check. Do not install Grok, create its source
directory, or fabricate observed fixtures. Local Grok capture/validation is deferred
until an actual source is available; retain the adapter extension point.

## DEV-009 — Native visual review without runner recording access (2026-11-17)

The owner explicitly approved the existing Codex Computer Use capture route for
synthetic App windows. XCTest verifies interaction and native geometry; the
authorized tool captures the real windows for Figma review. The test runner does
not request recording permissions. An opt-in serialized handoff permits captures
between geometry assertions, with acknowledgments only after image inspection.
On this desktop the menu entry was visible to the owner but unavailable in the
XCTest hierarchy. The explicit manual-entry mode still requires the real Dialog,
its 360-point width, and successful Open Dashboard assertions. A skip alone never
satisfies that acceptance check; the assisted case was executed and passed.

## DEV-049 — Save source settings without changing access

The editor updates only the source name, environment label, path mappings and
Codex profile rules. Compare the edited fields byte-for-byte before writing;
a permission re-grant is independent and its latest bookmark is preserved.
Re-granting updates only access fields for the same source identity so a
picker opened before a settings edit cannot overwrite that edit. Reject a
stale editor rather than overwriting newer configuration. Validate changed
mappings and rules without opening any paths. Existing sessions and
checkpoints are unchanged; saving does not rebuild the index.

## DEV-062 — Read session usage and costs from committed quotes

Observe the selected session's token and quote rows for the detail facts.
Show the cache-inclusive total and the sum of available estimates;
identify missing and approximate quotes. The overview's chart is separate
and bounded to 72 timestamp buckets. These reads include archived
sessions and do not touch original files or price tables.

## DEV-061 — Keep sidebar filters separate from displayed query text

Filter the session library by its indexed agent, environment or status.
An environment's displayed label is masked; its byte-exact identity is
used only for local filtering. Apply the same scope in search and match
navigation and preserve it when saving a Smart Group. Session metadata
without transcript events is still eligible for the filtered list.

## DEV-060 — Sort complete search matches before paging

Rank matching sessions by relevance, last activity or recorded total
token volume before taking a page. Count cache-inclusive input and output,
without adding reasoning again. Only volume-sorted searches refresh on
usage-only changes. Persist the order with Smart Groups; old rows retain
relevance.

## DEV-059 — Keep Smart Groups as live local searches

Save the named query in the existing app-owned saved-search table. Opening
a group starts the ordinary search with its original syntax and current
scope rather than persisting result rows. Sidebar labels use the display
masker. Removing a group removes only its configuration row.

## DEV-058 — Remove a source without deleting indexed sessions

Stop and await the source worker before marking its registration removed
and forgetting its bookmark. Retain the row, settings and checkpoints so
its existing library remains readable. Default installation leaves the
removed row alone; explicitly choosing the same agent and directory path
with a fresh grant restores it. Exclude removed sources from source
diagnostics and reject further ingest batches.

## DEV-057 — Start first-run indexing only after source selection

The first-run preview discovers filenames through the same authorization
as the indexer. Only supported sources with session files are selectable.
Setup completion is recorded before starting the selected workers. Users
can continue without indexing, and an existing library skips setup.

## DEV-056 — Reconcile Copilot usage inside the ingest transaction

Use producer event IDs and preserve the first occurrence. Reconcile the
per-model cumulative samples with call-level rows by file sequence; only
uncovered usage becomes a coarse token row. Ignore child usage and stale
decreases. Apply pricing to the final rows with the same quote mechanism
as other agents. Discover from the already-authorized root only.

## DEV-055 — Tie context usage to the measured request

Keep the measured input, model ID and recorded capacity together.
Settings → Thresholds stores optional model-prefix capacities in app
UserDefaults. Source-reported capacity wins; use the longest literal
prefix only as a fallback, and leave the ratio unknown without both
values. Changing fallback rules updates the detail without reindexing.

## DEV-054 — Share usage redlines between usage surfaces

Save per-agent redlines atomically in the app index, using the existing
usage-limit keys. A blank field clears that agent's value. Observe redline
settings separately from the time-series revision so editing a redline
updates the guide and headroom without rebuilding historical usage.

## DEV-053 — Reevaluate indexed status when thresholds change

Store status threshold preferences in app UserDefaults. The owned index
records the policy it reflects; a changed policy invalidates the previous
deadlines and prevents an older evaluator from overwriting new results.
Changing or resetting thresholds does not reread raw sources.

## DEV-052 — Read menu data only while the panel is open

Use the owned index for a committed snapshot of local-day totals, the
trailing 60 seconds of call-level usage, headroom and at most six active
sessions. Match the current display time zone. Refresh on index commits
and every five seconds while the native panel is visible. Reuse chart
buckets; the menu does not read raw files or retain a closed panel snapshot.

## DEV-051 — Refresh status from committed evidence

Infer a session’s status from the latest 8,192 indexed evidence rows,
without loading transcript text or inspecting processes. Committed event
changes schedule a refresh; use one timer for the nearest remaining
transition, with no idle polling. Reject a stale evaluation if its event
revision changed. An archived file does not establish a successful end.
Hover shows the reason, including the qualification on inferred approval.

## DEV-050 — Replay sources without resetting their checkpoints

An explicit rescan ignores the resume position for this pass while keeping
the saved checkpoint for the writer's race check. Live watchers serialize
replay with incremental work; a stopped source does not start watching.
Record the time of a completed discovery pass. Replay uses existing access
and dedupe keys, and does not clear archived sessions or stored quotes.

## DEV-032 — Guard index rebuild from incomplete usage history

Settings → Storage shows the app-owned database and sidecar size. Rebuild
search, usage and masked topic projections atomically from local indexed
records. Refuse to replace totals the source rows cannot reproduce.
Do not open agent files or change stored events, checkpoints or prices.

## DEV-029 — Archive only confirmed missing transcript files

After a successful discovery or a known-file watch event, the reader confirms
an absent leaf under the pinned authorized root without following symlinks.
The store marks the file and its sessions only if the observed checkpoint
still matches. Keep transcript, search and usage intact. Absence invalidates
older ingest writers and forces replay even when a restored file has the
same inode and contents. A different session at the same path does not
unarchive the previous one.

## DEV-010 — Native outer-window sizing (2026-11-17)

SPEC window sizes include native chrome. SwiftUI content minima alone produced a
960×652 outer window. A narrow AppKit bridge measures settled native chrome and
converts the 960×600 outer minimum to content constraints without a fixed toolbar
height. Its state belongs to window content; unchanged native values are not
reassigned. All six size/appearance combinations were executed and visually checked.

## DEV-047 — Register a custom source without replacing an existing one

Sources → Add Source records the agent, label, environment and read-only
permission after an explicit local folder choice. Read directory metadata
under that authorization. The store atomically checks agent, persistent
volume UUID, inode and directory creation time. An older row without stored
identity can match by its existing authorized directory. If the selected
folder occupies a registered pathname but does not match that source's
identity, report a path conflict. Check the current occupant separately from
the saved bookmark so aliases of the replacement also report a conflict.
Both outcomes leave the existing permission, configuration, checkpoint and
history intact. Registration does not read session files or start indexing.

Grant access again uses the same directory identity. Update a renamed
original in place and keep its identity, checkpoints and session history.
If the saved path still identifies the selected directory, preserve that
spelling so startup discovery and Projects continue to recognize a default root.
For a legacy custom source, require the old bookmark to resolve without
staleness to the same directory; a path match alone does not prove that.
A default source with no prior bookmark remains defined by its configured
path. The write checks that the source's saved path and permission still
match the snapshot used to grant access.

## DEV-038 — Commit JSONL batches against the expected checkpoint

Read the expected checkpoint before opening the pinned, read-only source
descriptor, then read the file up to its observed size. Preserve
newline byte offsets and keep at most a 1 MiB prefix of a physical line.
The adapter normalizes complete lines; record writes, decoder state and the
checkpoint share a transaction that rejects stale readers. A changed
device/inode, shrink, same-size modification, or parser version causes
replay with the adapter's existing dedupe keys. Older indexed records are
retained for the archive. This implements the common importer without
assuming any vendor's record format.

## DEV-048 — Separate index status from directory access

Source diagnostics summarize committed app-index records. A file is counted
as indexed only after a checkpoint is persisted. Keep partial, missing and
error file counts separate; exclude prompt-history buckets from navigable
session counts. Show only a recorded scan timestamp and a typed error
indicator, never source modification times or raw stored error text.

## DEV-039 — Normalize Claude Code files before indexing

Enumerate the authorized root descriptor without following symlinks. Use the
primary filename for file metadata and a valid recorded session ID for event
and usage ownership. A resumed copy can establish an original owner without
claiming its file or overriding an original event's order. Usage still merges
only compatible cumulative output into one billable response. A nested
subagent keeps its own records and resolves its parent when available.
Thinking stays outside the index. For oversized records, read the remainder
in bounded chunks from the pinned descriptor and retain only recognized tool
results with their identity and up to 2 KiB shared across each result’s text
blocks. Discard unrelated payloads as they are read. Successfully recovered
results do not count as unknown; malformed or unclassified records keep an
unknown marker without a raw fallback. During a v2-to-v3 replay, replace only
an empty marker that v2 would have emitted for the same committed file prefix.
Carry that boundary in decoder state until replay reaches it. The replacement
and checkpoint commit together. Keep archived, nonempty and unrelated rows.

## DEV-044 — Start indexing from an explicit source action

The Sources pane starts one in-process scan and watcher for the selected
registered Claude Code source; launching the app does not read sessions
(DEV-109 later resumes sources left indexing).
Keep bookmark access alive through both activities and release it after
Stop. Subscribe before discovery and coalesce byte-exact hints; unknown
paths and ambiguous events go through discovery before import. Reject a
replacement of the selected root, keep existing indexed history, and
resume from committed checkpoints on the next explicit start. Launch
behavior is refined by DEV-109.

## DEV-041 — Local Codex port and immutable compressed rollouts

The Codex decoder persists per-file model, cumulative usage and tool call
context. Only usable preferred transcript messages displace fallback text;
the writer removes those fallback events and their search entries in the
same transaction. Treat compressed rollouts as immutable. Validate every
frame before replaying the pinned file with bounded memory. A complete
physical cursor skips an unchanged archive; an interrupted replay starts
over with the same dedupe keys. This draft and the associated format
observations remain local pending the established publication review.

Keep plain replay offsets and oversized-frame recovery independent of zstd.
Archive checkpoints retain physical bytes at EOF; decompressed positions
are not handed back as source offsets or legacy replay evidence.

## DEV-042 — Read live usage from committed rollups

The app's token ledger updates minute and hour projections with raw event
writes. Exact range edges still use individual events. Chart revisions let
the visible Usage page reuse unchanged buckets and refresh after commits.
Keep rates with each priced event so a later correction uses the original
quote. The app reads the authorized external file or the bundle, keeps the
last verified bytes in its own index, and fills only unpriced records in
bounded background batches. A malformed edit cannot replace the active
rates or change an existing historical estimate. Keep the currency choice
with the app's presentation settings; the stored ledger stays in micro-USD.
A correction to a Claude response moves both its owner and project; usage
and cached savings leave the old rollup while the stored rate basis stays.

## DEV-046 — Read the Overview from the owned index

A session Overview observes one bounded database snapshot. Prefer the
recorded summary, prompt, reply, file touches and command results. Rebuild
Claude assistant text by producer message ID across physical records when
available, and otherwise from the same physical record, before masking and
making an excerpt. Replaying a retained resume copy can fill a missing
message ID on a matching record UUID and owner without changing any other
stored event fields. The v7 local integration replays both earlier public
checkpoints and the previous private v6 checkpoint.
Use the newest actions across structured and normalized records.
Each structured row replaces at most one call by timestamp, exact payload
and tool kind so repeat calls and tool results survive.
Omit oversized fields rather than clipping before masking. Catalog topic
terms must occur in the masked sample and match this session via the same
literal query the chip starts. Searching still opens the
transcript, and the Overview does not read working directories or execute
commands.

## DEV-028 — No session export (owner confirmed 2026-11-20)

The owner removed Markdown/JSON session export from the product scope. Full
transcripts remain viewable in the app, and Copy Resume Command and Show in
Finder remain available. No entitlement change is needed.

## DEV-040 — Browse projects from the local index

Observe the Projects catalog only when the page is open. An indexed project
ID wins when provided. An otherwise unattributed local or explicitly mapped
host workspace can join a catalog project only at its unique host root.
Collapse worktrees for both sides of that identity; keep the recorded
catalog path for display. An unmapped environment stays scoped by source
and environment.
Recognize default local sources by registered root and environment, independently
of how access was granted. Normalize unambiguous absolute path spellings by byte
and collapse Claude worktrees to their repository root. Keep parent traversal
and exactly two leading separators literal and scoped; do not read the filesystem.
Prompt-history buckets stay searchable but are not navigable project sessions.
The timeline uses indexed event times and fetches text only for the bounded
recent set. Mask complete activity text before shortening it for display.

## DEV-036 — Observe indexed sessions and one transcript page

The Sessions view observes committed metadata and the selected 128-record
transcript page separately. A moved or deleted paging anchor, or an older/newer
page emptied by a rewrite, restarts the transcript from the first page. Mask
display values before formatting; raw transcript data stays in the app's index. An explicit
reveal applies to one entry and expires after ten seconds, when the entry
leaves the view, or when the app loses focus. Markdown does not open links or
load images from transcripts.

## DEV-037 — Use the app-owned index for grouped search and navigation

Compile the query tree to literal FTS operands and bound SQL arguments. Keep
ranking and the first match in file order separate. Fetch text only for the
displayed 50-group page in the same read snapshot, then mask complete values
before cropping snippets. Full-text reads may use a reader-local 64 MiB
SQLite mapping to avoid copying hot pages. Dates use the display time zone;
`after:` includes the start of that local day and `before:` excludes it.
Directory filters compare whole components of recorded paths; the host
home is used only for `~/`. Observe commits to every table read by search,
including edits that change only event text. Refresh the same query and offset
with at most one query running and one pending refresh. Transcript navigation
uses the same filter snapshot as the result list. Resolve the preferred hit,
ordinal and neighboring keys in one scoped read, ordered by sequence and
row ID. Search refreshes retain valid selected events and only reseek the
transcript when the selected event changes.

## DEV-031 — Separate display masking and live index redaction

Display masking starts on and does not change stored text. Index redaction
starts off and asks before updating existing local text; later writes use the
same rule inside the writer. Preserve normalized identity and accounting;
pseudonymize recognized credential-shaped call and message links consistently.
Clear derived keywords after redacting underlying text. Preserve safe decoder
state unchanged and replay after omitting unsafe state. The guarantee covers
live searchable text rather than prior backups, SQLite free pages, or the
original source files.

## DEV-063 — Enforce workspace exclusions in the writer

Compile rules before applying them. Compare policy revision and checkpoint
on file commits. Match raw or mapped paths, retaining only session-key
fingerprints and file references as exclusion bookkeeping. A copied-history
placeholder cannot establish a workspace. Delete only confirmed matches
and publish usage changes with the index transaction. Invalidate only affected
checkpoints on rule changes and replay missing-workspace prefixes when trusted
metadata arrives. Stop active indexing before changing the rules. Do not
start stopped sources automatically.

## DEV-064 — Opt in to readable Claude thinking

Require explicit confirmation and stopped workers before changing the setting.
Enable marks only still-present Claude transcript checkpoints for replay on
the next scan; it does not start a reader. The index writer also enforces
consent and size limits. Disabling removes indexed thinking rows, including
archived copies. Leave source files, token usage and preserved reply rows
unchanged. Never store signatures, opaque blocks or partial thinking text.

## DEV-065 — Verify a confirmed manual clear against current index ownership

Clear scopes are an app-owned transaction. Recompute project membership and
check stable session and file identities before applying a confirmed plan.
Keep other session data and shared references; reset only affected file
checkpoints without starting a scanner. Scope clears subtract attributed
usage. Clear everything also removes aggregate-only legacy history and
rate limits. The source registry, preferences and saved searches survive.
Manual clear is separate from expiry, which must keep aggregate history.

## DEV-066 — Expire archived content while retaining attributed usage

Only a confirmed archive date ages into retention. Expiry deletes transcripts
and raw usage rows in one transaction and adds detached numeric totals at
identical timestamps. Keep source/workspace attribution for exclusions and
scoped clears; store only fingerprints to block replay of expired content or
already retained global token keys. Full rebuild and partial-minute reads
consult the retained amounts. Retention starts off (forever); explicit clears
remove retained usage for their scope as well as the reimport fingerprints.

## DEV-067 — Keep indexed previews, archives, and source reads separate

Tool results keep a two-KiB search preview. Store a complete body only if both
its decoded size and compressed size fit policy. Read a verified original
only on explicit request, using recorded line identity and the current
read-only source grant. Bound source display to 256 KiB; omit record locators
for over-limit lines. The viewer identifies truncation and never stores a
fetched source body. Index-time redaction applies to archives and source
previews. Lower limits remove only over-limit archives, not originals.

## DEV-068 — Copy resume text and reveal only the verified session record

Use the stored workspace and the source's current path mappings for Copy Resume
Command. Keep the environment reminder fixed so source metadata cannot change
shell syntax. Prompt histories and subagents do not supply resume IDs. Show in
Finder uses the existing read-only grant and the indexed file's device and
inode, plus the registered directory identity when available. Associate the
identity with the session when ingest confirms it, so reusing the same path
for a different file cannot retarget an older session. Existing indexes
confirm associations on the next authorized scan; migration does not read
source files. Neither button acts on an archived session or a removed source.

## DEV-069 — Use status evidence for live session activity

Derive the activity bar and status from the same committed evidence. Show the
most recent eligible unmatched call and its elapsed time; a recorded turn end
shows that the turn finished. A newer event, late result, archive or status
deadline invalidates the prior action. Show input for known shell tools only.
Apply the display masking policy before shortening it, and omit potentially
truncated command input. The timer is display-only; it never queries the
filesystem, process table, or index.

## DEV-070 — Fold tool results at their call without moving search evidence

Index the bounded normalized tool ID, using existing event metadata. Fold only a
unique call and following result in the same session. Child records lacking a
stable stream ID stay separate. Keep up to one result preview alongside each
visible call, skip folded results in both paging directions, and anchor result
search hits at the call. Keep the original event keys and indexed search data.
On explicit expansion, use the existing output archive and verified original
read. Mask whole available fields before excerpting, and flag input when only
its indexed preview is available.

## DEV-071 — Read original tool input by verified record, on request

Track the file and digest of a tool record when Claude's summary omits its
argument object or when a Codex or Copilot preview is clipped. A source replay
can add the locator without storing the original argument body. An explicit
read uses the current source grant and checks the pinned file, exact line and
boundaries. Show at most 256 KiB of complete input after applying the privacy
policy; do not show malformed JSON fragments or follow paths printed by tools.
Discard read bodies when the view closes. Retain an honest preview if the
original is gone or exceeds the limit.

## DEV-072 — Project typed tool actions from their indexed event identity

Store bounded action evidence with the deduplicated event. Maintain a
per-event file target ledger and incremental path/operation rollups in the
same write transaction. Unknown edit counts stay unknown and are never
treated as zero when aggregating. Use the event reference for each command.
Read outcomes by the specific same-session call ID and source sequence;
require a unique call and a unique later typed completion. Do not infer
paths from shell text, success from output prose, or a duration from time gaps.
Privacy redaction reprojects these same facts without keeping raw shadow rows.

## DEV-073 — Use the same typed facts in the multi-agent project timeline

Use the session overview's indexed proof for command outcomes and the original
event's file ledger rather than project-wide file counts. Rank eligible events
by timestamp and event ID before fetching content. Keep the original call time
and origin session when a late completion changes its status. Elide empty
wrappers only when a unique visible call covers them. Show up to three file
targets per event with a count of the remainder, and preserve separate result
text or unresolved entries. Apply the normal masking policy before excerpting.

## DEV-074 — Scope project charts to membership and retained identity

Build the project usage list and the selected chart from one consistent
snapshot. Use canonical live session membership and retained scope
fingerprints, never a display path or the unclassified catalog bucket.
Batch list totals in SQL; only draw the selected project's chart while
the Usage tab is visible. Exact half-open bounds and current display
zone drive the existing UsageWindow buckets. Keep cache inclusive totals,
stored quote amounts and unknown price disclosure. Include undated records
only in All totals. Retained-only projects show numeric history without
bringing back expired sessions. Refresh on observed index changes; no
periodic polling is required.

## DEV-075 — Save project pins by durable identity and reveal confirmed host paths

Use app-owned preference fingerprints for pins. Workspace and retained identities
use the retained fingerprint; catalog projects include their stable catalog key
rather than an integer row number. Pins do not store raw project paths. Recheck
the selected identity inside the write transaction. The list keeps its existing
activity order within pinned and unpinned groups.

Finder needs a current source-backed host path or an explicit mapping, not a
remote path with similar spelling. On click confirm the catalog target again,
walk only directory metadata without following symlinks, and reject known
remote or automounted paths before opening them. Hand the verified directory
to Finder without requesting a new grant or launching a shell.

## DEV-076 — Refresh deterministic topics from changed indexed documents

Queue only changed indexed conversations or distinct touched paths. Compute
off the ingestion writer from complete logical messages and known file names,
then apply only if the queued revision still matches. Keep per-session term
counts and exact document frequencies with cascading updates. Manual rebuild
uses the same ledger. Privacy changes invalidate counts and queue fresh masked
work. A session still being refreshed does not display outdated computed
labels. Rank with the existing TF-IDF rule, return at most five distinguishable
labels with literal search proof, and aggregate project labels only from a
current canonical member scope. Cap candidate reads, assembled message sizes,
and the distinct term set; use no polling while idle.

## DEV-077 — Group visible session rows with the Projects identity

The grouping preference is app-owned and starts off by default. Observe the
existing project catalog only on the Sessions page while grouping is enabled.
Use the canonical project ID, never the masked header name or raw workspace
text. Form sections from the already-ordered current rows; group order follows
the first hit, with original activity or relevance order within each section.
Missing project metadata keeps a visible row under Ungrouped. Retain search
and sidebar scope rather than changing the query or paging. Mask complete
heading fields before display, and fall back to the flat list if unavailable.

## DEV-078 — Read the same committed usage in Sessions rows and detail

Backfill one summary per session from the app-owned token ledger. Maintain
the summary in the same transactions as token inserts, corrections, ownership
transfers, quote backfill, and deletes. A background quote batch updates
each affected session once inside the same transaction. A library observation uses one indexed
join; opening and scrolling the list do not scan token events or start an
observer per row. The detail uses the same counters, keeping its turn query and
chart separate. Retained usage after a session expires continues to belong to
period and project totals, without creating a session row. Rows show compact
tokens and the selected display currency, with exact counts in accessible
labels and explicit partial, approximate and unpriced states.

## DEV-079 — Fold only confirmed copies into a continued transcript

Link the current Claude primary file and child session to canonical event rows
with matching recorded owner, stable event UUID and indexed content. Keep the
copy's physical order and block position; its reference never adds FTS, text,
usage or turns to the child. The default folded row identifies one contributing
original when known; multiple owners stay generic. Expansion pages only copied
previews, without the original file or archived tool actions. Re-scan a live
file from byte zero to reconstruct its references; a canonical body edit or
owner change invalidates old references. Deleting or excluding the canonical
event or child removes its references. No ancestry is inferred for a
source that has not demonstrated its copy format.

Session rows reserve their normal height during live insertion. The native list
can otherwise briefly allocate its one-line default to a new multi-line row,
letting the following row obscure its caption and click target.

## DEV-080 — Describe the running app’s signature in About

Use the bundle’s version and build. Validate this process with Apple’s
code-signing services and [the no-network flag](https://developer.apple.com/documentation/security/seccsflags/nonetworkaccess),
then render the embedded entitlement dictionary. The configured plist is not
runtime readback, and an invalid, unreadable or unrecognized profile cannot
verify the absence of network permission. This display does not replace
the release’s signed artifact check or zero-network observation.

The native About check takes an independent artifact receipt in
`TEST_RUNNER_AGENTDASH_ABOUT_ARTIFACT_RECEIPT`: version and build strings from
the built Info.plist and entitlement entries from `codesign -d --entitlements - --xml`.
Represent booleans as `true`/`false` strings and join array entries with newlines.
Compare the receipt against the running app’s display in English and Chinese.

## DEV-081 — Local clock and optional menu throughput

General persists just the display options. The clock uses
[Foundation’s locale hour-cycle override](https://developer.apple.com/documentation/foundation/locale/components/hourcycle)
for absolute times and period controls without moving any query or bucket
boundary. The default follows the system. Only an enabled menu label
observes recent call-level counts; its sampling matches the panel’s exact
trailing minute and wakes only on relevant token changes or to age out a
nonzero value. The detailed panel keeps its own visible-only read.

## DEV-082 — Present validated search filters as native tokens

The same bounded lexer that validates a query captures filter spellings. This
lets the native field show text and tokens without changing query bytes on
presentation or submission. Typed input is kept verbatim until submission,
and AppKit’s marked-text state prevents converting during composition.
Only removing or editing a token or text changes the query; filters are
global and remain in their original order, independent of the sidebar scope.
The session list’s Search Filters menu offers mouse removal with masked labels.
Keep filter management and result sorting beside the results so the native
search field has room for both tokens and the query at minimum width.

## DEV-083 — Fail closed on accidental test launches

Use a separate SyntheticQA build configuration and bundle identifier for
native tests, using the same frozen entitlements. The app's entry point
rejects a missing `--synthetic` argument before SwiftUI creates its app
delegate or model. Verify the signed identity, compiled guard and actual
early exit before a desktop test. Debug and Release keep normal entry
behavior; tests target only the isolated QA bundle.

An explicitly authorized QA launch opens the existing Dashboard scene after
startup, without relying on restored windows from the normal app. Native
diagnostics use the test window, never a complete application accessibility
tree. Keep normal Debug and Release entry and window behavior.
Refined by DEV-107: normal builds contain no preview fixtures and refuse
`--synthetic`.

Bind the transcript's match scroll position before laying out a new page.
An immediate scroll call after creating the scroll view could be dropped on
a fresh launch, even though the right match page had loaded. Keep a manual
scroll position when unrelated changes refresh the same page.

## DEV-084 — Keep user session titles separate from imported metadata

Write the optional override to the owned index; clear it explicitly to
resume automatic titles. Resolve the title and its origin once in the shared
session projection, using indexed user/summary lookups only. The first
prompt fallback skips slash commands and recognized injected context. The
app masks complete bounded values before shortening them for display, and
stored overrides follow index redaction both on write and during a scrub.
No added source discovery is needed for this projection.

## DEV-085 — Measure startup against a previously prepared QA index

Run `python3 Tools/measure-synthetic-startup.py /path/to/AgentDashboard.app`
against the signed SyntheticQA bundle. The tool verifies that bundle before
launching it, creates a UUID-scoped index with 1,000 sessions and 10,000
events in a separate prepare launch, then measures fresh processes reopening
that same index. Reopen rejects a missing index, and prepare rejects an
already used identity. The path comes from the app's temporary directory and
the UUID, never from an external database path.

The clock starts just before spawning each process and stops at a QA marker
from the known first session row after its AppKit draw pass. This includes
spawn and pipe overhead; it measures process startup with a recent disk
cache, without capture or keyboard automation. It does not measure WindowServer
presentation, normal Release startup, or a production-sized library.

## DEV-086 — Measure live updates after the actual watcher starts

Run `python3 Tools/measure-synthetic-live-update.py /path/to/AgentDashboard.app`
against signed SyntheticQA. A separate writer process enters the QA-only
tool mode before any UI or store setup. It creates and writes only its own
private UUID fixture directory in the QA container and removes it at exit.
The dashboard gets an agent and a fixture ID, opens the corresponding
generated source read-only, and uses the normal Start Indexing action's
controller. Release has neither test entry point.

Wait for both the real watcher and a baseline row. Then measure an append to
the existing JSONL and creation of a new session file, each through the
normal discovery or tail, store, and Sessions list. The intervals include
sending the small write command to the producer and end after AppKit draws
the matching Chinese title in the real list. The command
tests Claude Code, Codex, and Copilot CLI without keyboard input. It does
not measure derived topic or status debounce, compressed immutable rollouts,
or the load of a production-sized library.

## DEV-087 — Measure loaded-app memory and idle CPU with one million events

Build and sign SyntheticQA with Release optimization (`SWIFT_OPTIMIZATION_LEVEL=-O`),
then run `python3 Tools/measure-synthetic-resources.py /path/to/AgentDashboard.app`.
The generator supplies batches of synthetic messages to a separate prepare
launch, which verifies stored event counts and finishes topic and status work.
The timed runs reopen that same isolated index. One waits for the real
transcript to draw; the other closes that same window normally and checks
that the Dashboard, Settings and menu panel are hidden. The menu item remains
registered. Neither run starts a live source read.

After a four-second settling interval, the tool samples that PID's physical
footprint and RSS and computes single-core-equivalent CPU usage from its
cumulative user and system time. No accessibility access, screen capture or
keyboard input is used. This tests a stable library with the menu panel
closed; rendering the panel and workloads that change the library are
separate cases.

Pass `--mode usage` to sample the visible 24H chart on the same fixture.
Its three series contain older in-period usage, with no expiry during the
sample. QA-only markers verify initial report and headroom reads, a
drawn chart, continuing NOW ticks and zero additional usage reads after
settling. Process I/O alone cannot establish that a cached index was not read.

## DEV-088 — Schedule usage reads at changes and real deadlines

Menu usage, the optional throughput label and limit cards observe owned
index changes. Readings include the next change caused by the clock;
one-shot wakeups handle trailing-window entry and expiry, quota reset or
freshness, displayed session minutes and local midnight. Empty readings
without a known change have no timer. Nearby expiries can share a read.

The Usage page refreshes its report when period or comparison membership
changes, and refreshes only the chart when its trailing minute changes.
Its five-second NOW animation moves the range used for drawing, without
querying usage or rebuilding the plot. Clock or time-zone changes resample
the visible consumers; custom reports do not acquire a rolling deadline.

## DEV-089 — Measure the native first screen and scrolling on 50,000 messages

Build and sign the optimized SyntheticQA bundle, then run
`python3 Tools/measure-synthetic-transcript.py /path/to/AgentDashboard.app`.
A separate prepare process uses the project generator and verifies 50,000
stored messages. The sample warms a short transcript and times the same
selection binding the native list uses until a clipped message row draws.
It checks a 128-message first page and the actual next cursor page.

The window's display link requests 60 Hz. Each sample moves the real
AppKit scroll viewport, runs pending view display and submits the layer
transaction. Measure completed scroll updates, frame work and deadline
misses, and require actual new message rows to draw in the viewport.
These are view and submission measurements; they do not sample final
display pixels or WindowServer presentation. No desktop capture, keyboard
input or user source is involved.

## DEV-090 — Measure complete period switching in the native Usage view

Run `Tools/measure-synthetic-usage-period.py` against the signed, optimized
SyntheticQA build. It uses the period picker's binding and times until the
new chart's draw pass completes. A separate fixture holds 1M verified
token rows with stored synthetic quotes. The probe checks the selected
period, exact report totals and chart totals; it records query, plot and
end-to-end time. A warm initial chart excludes process launch but does not
assume every other period's database pages are already resident.

Keep the chart mounted while replacing a report and hide the stale scope
during loading. Rolling and fixed periods share their chart structure;
fixed ranges have no visual timer. Draw each line as a batch of unchanged
data points and derive obstacle coordinates from the actual linear scales.
Use existing scope rollups for agent-wide summaries and a ranked minute
cost index for long ranges. For middle ranges, seek by rank and time at
each of a bounded number of distinct values, skipping ties outside the
window. Scan unresolved scopes by time; partial-minute facts and
project/model filters remain exact. Reuse an unchanged chart and its last
peak-label plan only when the data and resolved geometry match. Measure
and place the three viewport blocks with the same size proposal.

Start a reader from the period selection; the view adopts it only if
its full request still matches. Cancelling or leaving the page cannot
publish a previous scope.

## DEV-091 — Check native responsiveness during a real price-file sweep

Export an owned fixture from the Release Package test, then use the
signed, optimized SyntheticQA app:

```sh
fixture=$(uuidgen)
AGENTDASH_NATIVE_REPRICE_EXPORT="$fixture" \
  swift test --package-path Packages/AgentDashKit -c release \
  --filter exportNativeRepricingFixture
python3 Tools/measure-synthetic-repricing.py /path/to/AgentDashboard.app --export "$fixture"
```

The exporter verifies one million eligible rows and one previously
quoted row. The app checks the transferred index and renders its old
totals before accepting an atomic replacement inside its private
synthetic price directory. Its normal watcher loads the price table.
Measure file change to the final drawn total, and two actual period
selections while the sweep is active. The historical estimate remains
included at its original price. No real price table or keyboard is used.

During a bulk sweep, combine committed usage revisions before redrawing
and flush the last revision at completion. Explicit period selections
still read the current index. The worker uses bounded 2,048-row
transactions and yields between writes; hidden or unchanged pages do
not start a polling loop.

## DEV-092 — Measure and reuse adjacent search pages (FR-SR, NFR-4)

Start the 150 ms deadline at the edit itself. Keep the native list mounted
during queries but hide its stale rows and controls. Rank and count in one
committed read, then retain at most two pages of masked result rows for that
query, sort, filter and privacy revision. When the user opens a retained page,
the normal search observation still revalidates it against the index.

Export the same million-event workload used by the search package benchmark,
then measure the actual result list in the signed, optimized SyntheticQA app:

```sh
fixture=$(uuidgen)
AGENTDASH_NATIVE_SEARCH_EXPORT="$fixture" \
  swift test --package-path Packages/AgentDashKit -c release \
  --filter exportNativeSearchFixture
python3 Tools/measure-synthetic-native-search.py /path/to/AgentDashboard.app --export "$fixture"
```

The runner prepopulates the search binding, invokes the same page action as
the Next button, and measures through the first visible result row draw.
It checks exact counts, disjoint pages and the refreshed count at the same
offset after a synthetic commit. The timing reports both the full duration
and the duration excluding only the prescribed debounce. No keyboard is used.

## DEV-093 — Check cold page transitions and broad OR (FR-SR, NFR-4)

The signed SyntheticQA runner's `--boundaries` mode walks the million-event
fixture from page one through eight, then back twice. Check every ranked
identity and the selected session, including crossings that must read an
uncached result page. Then repeat broad OR alone for latency, using a
narrow prefill between samples, and verify that a real event rewrite
empties the tail page and returns to page one with the exact new count.

The FTS reader uses a bounded, reader-local 256 MiB virtual mapping so
large index reads can reuse mapped file pages. Tally consecutive hits
locally, merging by session when the rows are interleaved. Keep the same
BM25 ordering, exact totals, and masking before highlighting; reuse the
last snippet only for byte-identical input within that read.

## DEV-094 — Restore the offline pricing maintenance commands (FR-COST, SEC-7)

Keep the developer executable out of the App target. It uses the existing
ADPricing decoder and cost estimator, and emits only accounting summaries.
Inventory and historical preview require an explicit standalone index copy;
they reject WAL format before opening SQLite to avoid touching an active
database or its sidecars. A preview reports hypothetical quotes separately
from stored quotes and possible fills of previously unpriced events.

Installation is explicit and append-only against both bundled and installed
tables. It stages in the destination directory and atomically replaces only
the external pricing file. Reject an unreadable or symlinked destination
instead of silently overwriting evidence. No user price file is written by
validation or inventory.

## DEV-095 — Read Copilot's native workspace title (ADP-CP, FR-SR)

Read only the title scalars of the optional sidecar next to a registered
Copilot event file. Use the native `name`, then `summary`; malformed or
absent sidecars preserve an already indexed title. A user title stays
separate and wins. New Copilot records no longer copy the prompt into
the agent title field; the ordinary first-prompt fallback remains in
the index view.

Map a sidecar notification only to an already known event file. On
an unchanged event checkpoint, refresh the title without reading event
bytes. A metadata-only workspace does not enter the transcript index.

## DEV-096 — Use the native Sessions divider for responsive widths

Apply the specified 300/356/420-point defaults to the actual native
list pane. Keep its mounted search, selection and transcript; the narrow
detail uses a 2×2 fact grid. A user drag overrides the interpolated
default and is persisted as an App presentation preference. Limit the
mouse handler to a gesture that starts on the Sessions divider in its
own window.

Verify geometry without input. Verify drag and relaunch with the
explicit native visual review handoff; a skip outside that handoff
does not attest pointer behavior or persistence.

## DEV-097 — Keep Token Usage chart series distinct (FR-TK-1, §11.4)

Give vectorized plots explicit identities for each agent, combined
throughput and cumulative usage. Implicit grouping on macOS 27 joined
these paths and discarded the agent strokes and the cumulative dash.
Keep the selected metric and periods together when their intrinsic
width fits; move periods below the heading when it does not.
Verify the native strokes and heading at three sizes in both appearances.

## DEV-098 — Read the model in Copilot's per-call usage (ADP-CP)

Some real `session.usage_record` rows carry the model only inside the
usage object. Read it ahead of session metadata so a call keeps its
explicit model and time. Bump the parser version so files with skipped
calls replay; reconcile the existing checkpoint remainder as those
calls arrive. A synthetic v4 checkpoint test verifies that a preceding
call replaces its covered volume and a subsequent call adds new volume.

## DEV-099 — Quote the observed Copilot spelling of supported Claude models (FR-COST)

Use exact aliases for the dotted Fable 5.1, Haiku 5.5, Opus 5.5 and
Sonnet 5.5 versions. Anthropic's
[model catalog](https://platform.claude.com/docs/en/build-with-claude/claude-platform-on-aws)
identifies the corresponding dashed API IDs. Do not normalize punctuation
generally or treat unknown labels as a public model.

Add the [published Opus 5.5 launch rates](https://www.anthropic.com/news/claude-opus-5-5)
effective 2026-09-22. Existing rate entries are unchanged. Earlier dates
without verified rates and unrecognized labels stay unpriced.

## DEV-100 — Verify access without mounting a volume (SEC-3)

Source access checks, indexing and identity probes resolve bookmarks
without UI or mounting volumes. Verify Access rejects a bookmark that
resolves to a different folder instead of showing it as readable.
Identity lookup can still recognize a renamed directory during permission
renewal; a status check does not renew the grant.

## DEV-101 — Use a layered macOS app icon (§11)

The Finder and Dock icon uses an Icon Composer document with original
vector layers: a glass surface, a search lens and a usage signal.
Xcode compiles the appearance variants and applies the system mask.
The menu bar keeps its monochrome symbol.

## DEV-102 — Keep session cost and context values readable (§11.2, §11.8)

The estimate label stays secondary; the currency amount is a primary value.
The context counts may wrap and the percentage is displayed separately.
A one-row header fits the uncompressed fact widths before switching out of
the two-column grid. Short date and turn facts no longer consume the same
width as long values. No usage or pricing calculation changes.

## DEV-104 — Keep source and accounting decisions consistent (FR-SRC-2, SEC-7, ADP-CP)

Use the same workspace normalization for Projects and privacy mappings.
Compare mapping edits by UTF-8 bytes, clear newly excluded index data in
the save transaction, and recheck previously excluded keys only when the
changed source supplies an authoritative workspace. Legacy exclusion keys
can be associated with that source if all their tracked inputs agree.
When upgrading an older index, reapply existing rules to live rows and
retained usage in one migration so previously missed matches are removed
before the index is visible. No agent source is read during the migration.

Resolve bookmark health at startup without enumerating files. Verification
and indexing accept the same physical directory across APFS aliases and
reject a replacement. Store a fixed file import error without discarding the
last checkpoint; clear it after a successful retry.

Backfill valid model-less Copilot calls as unpriced. Attribute their counts
to a uniquely identified covering checkpoint only for reconciliation,
without assuming a model price or changing the independent CLI audit.

## DEV-105 — Reconcile anonymous Copilot calls across cumulative samples (ADP-CP)

Use the first complete checkpoint remainder that covers every component in
exactly one model, even if other models are present in that same sample.
Once overlap is established, remove earlier partial fallback past the
call's position. No timestamp, model or price is assigned to the exact
call. Replay rederives already stored fallback and clears only a verified
same-file old usage placeholder, leaving genuinely unknown events intact.

The accepted coverage is measured in file order. Earlier credited fallback
cannot cover a later call. A match can shrink one model's remainder enough
to make a pending call unique, so retry until no further unique match is
available. Replaying a v7 file recalculates its checkpoint and session totals.
When no first match is unique, compare the total for each counter and try a
complete allocation of whole calls to the remaining per-model counters. This
can establish coverage without identifying the actual models. Only apply a
complete proof; earlier credited volume remains credited. Bound the work per
session and leave the separate counters if a proof cannot be completed. Parser
v9 replays older sources to recalculate the same app-owned projections.

The owner deferred the 30-minute offline observation as a gate for 0.1.0.
The no-network restrictions and static verification are unchanged.

## DEV-103 — Keep menu bar actions in one row (§11.5)

Replace the prototype's three stacked footer items with a single native row
so the panel can show more of the active sessions. Keep Open Dashboard on
the left and Settings and Quit on the right. All three keep text labels,
their existing actions and their shortcuts; hover help shows the bindings.

## DEV-106 — Index session self references; keep the house format (NFR-3, FR-STO-1)

A deleted session checks both `sessions` self references. Without an index,
clearing or expiring N sessions scanned the table N times: deleting 20,000
synthetic rows took 4.98 s, against 0.04 s with partial indexes on the non-null
parent and resumed-from IDs. The `session_parent_indexes` migration adds those
indexes with immediate foreign-key checks, so an upgrade skips GRDB's deferred
whole-database check; results and stored values are unchanged. Per-record
lookups in the ingest writer and the project usage breakdown use GRDB cached
statements with the same SQL.

The code consistently uses four-space indentation and has no formatter
configuration. A default `swift-format` lint reports mostly layout
differences, so the code is not mass-reformatted. Its remaining suggestions
(cursor `forEach`, file-scope `fileprivate`) do not change behavior.

## DEV-107 — Keep synthetic previews out of normal builds (SEC-3, SEC-7, §15.4)

Refines DEV-083. Preview seeding lives in a file compiled only with
`AGENTDASH_SYNTHETIC_ONLY`, so Debug and Release contain neither the fixture
data nor the code that writes it. Those builds now refuse `--synthetic`
before the app delegate or model exists. Without the refusal, such a launch
would silently open an empty temporary index under the normal app's bundle
identifier, container and preferences domain instead of an isolated test
bundle. No test, tool or procedure launched a normal build with the flag:
measurements and UI tests require the signed SyntheticQA bundle. Launches
without the flag are unchanged.

## DEV-108 — Optimize the measured bottleneck (NFR-3, NFR-4, NFR-5)

The release first-index benchmark indexed the 5 GB synthetic corpus in
78.6–99.8 s (50–64 MB/s) over four runs, within NFR-3; the index was 21% of
the raw size. In a 30 s sample taken mid-run (about 35–65 s into an 80 s
run), the single GRDB writer was busy 95% of the time, while the three parse
threads were busy 25–30% and otherwise waited for it. Writer time was SQLite
69.5% (FTS tokenizer 15.3%, WAL writes 9.7%; the rest was not attributed
further), LZFSE archive compression 14.2% and price quoting 6.9%. Per-line
decoder-state encoding (mostly Codex and Copilot) and discarded reasoning
records run on parse threads, so changing them would reduce CPU but not
import time in that window. They are unchanged; skipping lines before decoding
would also stop counting malformed ones as unknown. Moving compression out of
the writer is the largest non-SQLite candidate; it must keep DEV-031's
in-transaction redaction decision.

Token-volume search order reads `session_usage_rollup`, the total Sessions
rows display, instead of summing the ledger per matching session. In the
package benchmark (`swift test -c release`, warm P95 of 20 queries; two
benchmark runs) with 1M synthetic token events, broad-OR P95 fell from
138.0/142.8 ms to 54.6/46.7 ms and a mixed query from 105.4/112.5 ms to
15.8/15.4 ms. This is query time, not NFR-4's in-app edit-to-result timing;
the app's native search fixture has no token events, so token order was not
timed in the app.

On a signed, optimized SyntheticQA build with 1M token rows, period
switching measured P95 78.6 ms (tokens) and 78.4 ms (cost). Chart data
derivation took at most 0.8 ms of that, so the chart view is unchanged.

## DEV-109 — Resume sources left indexing at launch (FR-SRC-2, NFR-2)

Refines DEV-044 with the product owner's approval. Starting a source, from
onboarding or Settings → Sources, sets `sources.resume_indexing`. Stop
Indexing clears it, and so does a watched source that stops on denied
access, a stale bookmark or a replaced root, because each needs the user
before indexing can continue. A missing folder or unmounted volume is
reported as one of these, so it also stops resuming until started again.
Other failures, such as a store or file-event error, keep the flag and
retry at the next launch.
Removing a source forgets it. Quitting the app leaves it set, and waits up
to 2 s for a queued flag write so a Stop just before Quit is kept. At launch the
app opens the index even when no window is restored and starts each enabled,
registered source whose flag is set, from its committed checkpoints. A source
the user stopped stays stopped, first-run onboarding is unchanged, and a
library from 0.1.x has no flags, so its sources resume only after the next
explicit start. The flag is written in call order off the main actor, so a
quick start and stop cannot land reversed while an import batch holds the
writer.

## DEV-110 — Write only changed topic terms (§10.2, DEV-076)

A topic refresh replaced every term row of the session and, through the
triggers, its document frequencies. A long live session holds up to 65,536
terms, so each new message rewrote all of them; the signed 0.1.2 candidate
wrote about 144 MB per refresh while one long Claude Code session was
active. The ledger now compares the new counts with the stored ones and
inserts, updates or deletes only the differing terms. Document frequency
follows term presence through the same insert and delete triggers, so the
stored ledger and frequencies are identical to a full replacement.

## DEV-111 — Wait 30 s before refreshing topics (SPEC §7 step 5, §10.2)

Topic refresh ran as soon as any session had queued work, so a long live
session re-read all of its messages after every committed import batch
(about 10% CPU over 10 minutes in the 0.1.2 measurement). The pipeline now
waits 30 s after queued work appears, as SPEC §7 step 5 asks, and then
refreshes everything queued by then. A busy session refreshes about once per
wait instead of once per batch; work that lands while a refresh runs is read
in that same refresh. Queued work stays in `topic_jobs`, so quitting during
the wait loses nothing. SyntheticQA waits 1 s so UI checks still see topics
promptly; package tests pass an explicit delay.

Refines DEV-076: while newer work waits, a session and its projects keep
their last computed labels instead of showing none, so a live session's
labels trail its newest messages by about one wait. Turning on index
redaction still clears every computed label at once, an exclusion deletes
the session with its counts, and each shown label still needs literal search
proof in the current snapshot. Two cases can now trail by up to one wait:
with index redaction off, a value the topic masker recognizes as a secret
only after a later fragment of the same message arrives; and a session whose
file became prompt history, which shows no labels once refreshed.

## DEV-112 — Resolve the synthetic launch flag at compile time (SEC-7, DEV-107)

Refines DEV-107. Shared app code reads `isSyntheticLaunch`, which checks
`--synthetic` only in the SyntheticQA build and is a constant `false` in
Debug and Release. Code that exists only for SyntheticQA compiles only with
`AGENTDASH_SYNTHETIC_ONLY`: synthetic option and environment reads, the launch
window size and appearance, and the in-memory login item. The constant still
guards normal behavior that SyntheticQA skips, such as preferences, default
sources and the general pasteboard. The app target builds without
whole-module optimization, so another file's constant does not remove a
branch. Before this change, a normal build could get the flag only as the
executable name (`argv[0]`). It passed the entry check and opened a
temporary index; it now runs as an ordinary launch, with the normal index,
preferences, sources and price table. Every other launch is unchanged.

## DEV-113 — Show committed session usage in project member rows (§11.3, DEV-078)

Projects → Sessions rows read the same per-session rollup as Sessions rows,
so both pages show the same tokens, cost, partial, unpriced and approximate
states for one session. The value is the session's committed total and does
not follow the project period, which applies only to the project totals and
chart; the product owner confirmed this on 2026-11-30. A session with no
usage yet shows the empty indicator. The Projects snapshot joins the rollup
by session row ID inside its existing read, with no IN lists or per-row
observers. Because the snapshot reads the rollup, its observation tracks
that table and refreshes rows even when the period is invalid and no token
events are read. A rollup changes only in the same transaction as a token
event insert, delete or ownership move, a foreground price correction, a
background quote backfill batch, or a session delete, and each of these also
writes token events or sessions, so this adds no unrelated wakeups. The
catalog read by session grouping, topics and project controls omits usage
and does not track the rollup.

With 20,000 sessions, all with usage, an optimized package build measured
the catalog read at 50.6 ms median, up from 43.5 ms. The whole store-side
Projects usage snapshot (200 projects, 100,000 token events over 30 days;
P95 of 20 warm runs, Day, Month and All, with and without chart) was already
100–332 ms before this change, and 143–384 ms after it in the first round on
a busy machine. Its first-round medians suggest the join adds about 20–30 ms
without a chart; a second round under heavier load was not reliable. NFR-5
covers Token Usage periods, not Projects; making the Projects period switch
fast at this scale is separate work.

## DEV-114 — Keep archive compression in the writer (NFR-3, DEV-108)

DEV-108 named moving LZFSE out of the single writer as the largest
non-SQLite first-index candidate. A prototype compressed archived tool
output on the parse threads before the write transaction and let the writer
use the result only when its in-transaction redaction setting, archive
limit and text matched (DEV-031), so stored bytes stayed identical. On the
5 GB synthetic corpus (`swift test -c release`, interleaved runs on a
machine busy with other work, hence slower than DEV-108's runs), the
baseline indexed in 100.2–108.7 s over three logged runs and the prototype
in 100.7 and 120.8 s over two: no measurable gain. In 15 s samples about
20 s into one run of each (sampling slows a run), compression had left the
writer (14.7% of its time before, 0% after), yet the writer stayed 94–96%
busy; the cause was not isolated. The prototype added a second encoding
path for no measured gain, so it was not adopted. Compression stays in the
writer.

## DEV-115 — Capture README screenshots from invented showcase data (§15.4, DEV-107)

README screenshots come from `--synthetic-showcase`, a launch mode of the
SyntheticQA bundle only; Debug and Release compile none of it (DEV-107). It
seeds 13 invented sessions from Claude Code, Codex and Copilot CLI in five
projects under `/Users/demo/Projects`, in English and Chinese, with mixed
statuses, tool actions, per-minute usage over the last 24 hours and one
Codex limit reading. Nothing is derived from real sessions. Times are
relative to the launch minute and the jitter is seeded, so captures differ
only in clock labels and in how usage falls into the chart's 5-minute
buckets; totals are the same. Usage is quoted with the bundled price table
and uses only priced models, so no unpriced or missing-rate notes appear. Sources use
the default roots under the synthetic home, so sessions group by project
across agents. `ReadmeShowcaseTests` captures Sessions search, Token Usage
and Projects in English and Simplified Chinese at 1120×720 in dark
appearance. It is opt-in (`AGENTDASH_README_CAPTURE=1`), so routine UI runs
report its two tests as skipped and produce no README images.

## DEV-116 — Adopt the gated M6 Dynamic Island contract (FR-001 v0.3)

The owner confirmed D-I1–D-I7 on 2026-12-03; their values are in
[SPEC §17](SPEC.md#17-decision-log). The 0.1.x read-only dashboard ships first.
M6 Observe needs no hooks. Connected adds a private file exchange; only the
user-run installer may edit personal hook entries. Respond is independently
opt-in per agent, after a real client proves fallback to its native prompt.
Precise Jump is the only planned Apple Events use. The v0.3 display fit and
failure criteria are in [SPEC §19](SPEC.md#19-dynamic-island-fr-001-v03-m6).
No entitlement, runtime behavior or agent capability is established by this decision.

## DEV-117 — Tie Connected terminal hints to a start (ISL-50, ISL-73)

Track the latest activity and the latest start/end separately. A late start or
end can correct the terminal and directory without rewinding a newer prompt.
Unknown or expired evidence falls back to the indexed session, when available.
If directory exclusions are set, a hook-only card without a permitted current
directory stays hidden. Distinct starts in the same millisecond leave no
terminal hint until a newer start; the UUID does not indicate which came last.
Idle feeds refresh when a hint expires, and Jump checks the same deadline at
click time. The spool schema and sandbox grant are unchanged.

The lifecycle bridge checks registration and publishes through one
opened private spool. It binds the queue and recovery directories and
revalidates their names before writing. A concurrent rename cannot
redirect an already opened descriptor into the replacement. This does
not make the directory operations an atomic revocation transaction.
The callback remains silent and does not recreate a missing spool.

## DEV-118 — Preserve the island's pointer target at the screen edge (ISL-1–4)

Set the panel's status-bar level after enabling floating behavior. Enabling
floating behavior resets the level below the menu bar, so an accessibility
button action can succeed even when a native mouse cannot hit the same button.
Keep the panel non-activating and retain its measured fit.

## DEV-119 — Dismiss an expanded Island without claiming the click (ISL-84)

Pointer exit cannot dismiss a panel opened while the cursor is already
outside. While a window is expanded, observe mouse-down delivery to other
windows and apps and collapse the panel. Keep clicks in the expanded
window and return the original event unchanged. Stop both observers on
collapse or screen removal; neither observer handles keys or collects
click details. This changes presentation only and does not request access,
answer a request, or change the Done timer.

## DEV-120 — Bind failure Jump to that turn's terminal (ISL-61)

Offer Jump only when a permitted Connected start is strictly older than
the failed turn's indexed prompt and has a process identity. Capture the
scope when the banner is made. An end, newer start or loss of eligibility
removes the action; refreshing the old banner cannot give it a replacement
target. Recheck that scope and the running instance before activating.
This action activates the app only. A missing process leaves the error and
the Dashboard action visible.

## DEV-121 — Import one private sound snapshot (ISL-64)

Validate a versioned manifest and bounded regular audio files against a
pinned, local folder selected in Settings. Copy only validated bytes into
one atomic App container snapshot after releasing the source grant; keep
no source path or bookmark. Pin each storage directory without following
symlinks before opening or replacing the leaf. Use the existing folder
picker and sandbox entitlements. Missing clips and a failed playback fall
back to built-in sounds under the same sound preferences.

## DEV-122 — Share terminal proof between Done and Failed banners (ISL-60)

The confirmed Done banner uses the same earlier-start and current-scope
checks as Failed. Changing from waiting for reply to completed for the same
confirmed turn retains the target. A later prompt, different lifecycle, end
or privacy decision invalidates it. The Done timer and its hover pause
remain independent of app activation.

## DEV-123 — Limit the mute chord to the Island keyboard panel (ISL-63)

Register ⇧⌘M only in the same keyboard-opened scope as Escape and Open
Dashboard. Toggle the footer's existing sound preference on a complete
press and release; muting stops Island audio without changing other
event settings or system volume. Register no shortcut in a hovered or
pointer-opened panel.

## DEV-124 — Show the live hook directory, open only after revalidation (ISL-73)

Connected Settings displays the directory currently opened by its reader.
Bind the Finder button to the reader generation that displayed it.
Before the explicit action, resolve the same security-scoped bookmark
and recheck the expected host path and saved directory identity.
If the directory is no longer valid, drop the published connection and
leave the selection available for reauthorization. This does not open a
replacement or invent a pending-request count for the non-blocking tier.

## DEV-125 — Use native Space eligibility for passive full-screen activity (ISL-86)

The optional setting uses AppKit's full-screen collection behavior on each
selected display. Collapsed activity and result banners use
`fullScreenPrimary` to stay out of other apps' full-screen Spaces; an
explicitly opened Monitor uses `fullScreenAuxiliary`. The Island panels
remain borderless and non-activating. In the native regular-app control,
`fullScreenNone` did not keep a window out of other apps' full-screen Spaces.
Build a new panel when the required behavior changes: modifying the flags
of an existing window did not move it out of an already joined native
full-screen Space in the signed probe. Neither the global foreground
presentation flags nor another app's window bounds establish per-display
full screen. No new permission or observation of other apps is needed.

## DEV-126 — Keep journal backlog off the notification path (BR-2)

Write the private recovery record and queue entry before best-effort
compaction. Each non-blocking helper inspects at most 16 directory entries
for superseded records, without waiting for an App reader. Drop entries
only when the retained status or lifecycle boundaries in that batch already
supersede them. Recovery still checks the entire journal; later callbacks
continue compaction and the 24-hour pruning policy is unchanged.

## DEV-127 — Keep the compact ears on the session count (ISL-88)

The collapsed Compact view uses a single activity mark and the session
count. It leaves the chosen Standard readout in preferences so switching
back restores it. The Monitor and result banners still have their full
presentation. Do not expand an ear in response to a longer alternate
readout.

## DEV-128 — Confirm the Jump result without taking focus (ISL-55)

After a current request reports success, collapse the Monitor and show a
click-through confirmation on its display for two seconds. App activation
alone names only the app; confirmed precise selection can add its tab and
split positions. The confirmation contains no title, path or session
content. A failure, cancellation or obsolete request never presents
success. Opening the Monitor, hiding the Island, or losing the selected
display clears the confirmation. An in-flight banner Jump uses its own
request identity; returning to the same banner after opening the Monitor
does not make the older request current again.

## DEV-129 — Render the plan body without enabling Respond (ISL-40)

Use Foundation's Markdown presentation intents to project text into
native blocks, keeping only supported inline styles and no link or image
attributes. Bound the raw input and mask before parsing. Check the original
visible projection in memory when the raw mask changed, and withhold the
preview when it disagrees with the sanitized copy. Mask the whole visible
plan as well as each block or cell; use plain masked text if redaction
spans block boundaries. When there is less than
120 points for the middle, keep the heading and safe footer actions and
show the summary. Only the opt-in SyntheticQA fixture supplies a plan so
far; there is no request feed, decision or new permission.

## DEV-130 — Project passive approval details before clipping (ISL-21)

For already-normalized unified diffs, match secrets against the original
text and against the complete old and new sides without their diff
markers. Apply the resulting ranges to display rows without renumbering
them. Keep standard missing-newline markers and omit free-form file
metadata and section labels. Reject invalid hunk counts; expose at most
200 rows. Commands and directories are bounded, masked text. Mask MCP
credential fields and named header values before formatting, including
in JSON encoded as strings, and display at most 40 argument lines.

The opt-in SyntheticQA panel keeps the heading and footer fixed and
offers Dashboard for clipped or unavailable detail. These views neither
run the displayed command nor deliver a response. Mapping live request
payloads remains dependent on the verified clients.

## DEV-131 — Show the head and count of a passive approval queue (ISL-23)

The read-only presentation orders a normalized snapshot by receipt
time, with request ID as a stable tiebreaker. Duplicate IDs make that
snapshot unavailable. The oldest request owns the detail; the queue
shows no more than nine waiting summaries and retains the full count.
Labels use the approval detail credential policy before folding them
onto one line and clipping.
The header and footer stay fixed. Less room folds the waiting rows into
an ear count before replacing the detail with a summary. Verify ten
requests in SyntheticQA without registering blocking hooks or sending a
decision.

## DEV-132 — Keep native question drafts local until the client is qualified (ISL-30)

A normalized question keeps the order of its distinct labeled options.
Single and multiple answers start empty; going back preserves a
question's draft. Other replaces a single answer only after valid
input, and can join a multiple answer. Preparing the final draft in
SyntheticQA never sends it. The preview captures number and Return keys
only in its explicit, owned keyboard mode, and the Island can take key
focus only during an explicit Other edit. The ordinary App has no
fixture route or new key focus path.

## DEV-133 — Bind permission replies to a pending request and live reader (BR-3)

The qualification mailbox publishes a random request ID, the matching
session and the current reader's heartbeat owner, without tool arguments.
The wait uses a monotonic deadline. It only accepts a matching 0600 reply
while the original spool, heartbeat and kernel lease are still current.
It removes the reply and does not deliver it twice. A discarded request
cannot be revived. Release or failure yields no decision.
The developer-only fixture uses the same mailbox and existing reader lease.
The packaged bridge and installer still expose only lifecycle callbacks.

## DEV-134 — Qualify permission actions through the selected App spool (ISL-20–25)

The SyntheticQA mailbox lane uses the real bookmark selection and reader
worker. Its buttons act on a captured pending request in the current
worker generation; restarting, disconnecting or quitting closes that
channel. The reader pins its mailbox directories for the lifetime of the
grant. Collapsing the non-activating panel does not answer. The fixture
discloses only its fixed test Write and leaves production enrollment and
other tools or client surfaces out of this lane.

## DEV-135 — Qualify explicit question submission separately from Write (ISL-30–31)

The signed SyntheticQA panel can review the fixed three-step questionnaire.
Choice edits, preparing the review and collapsing the panel do not respond.
Send requires the same visible presentation, pending request and reviewed
answers. Answer in terminal releases the hook without submitting a choice.
Replacing the request drops the draft; closing and reopening the same request
keeps it, with a new presentation identity. No desktop key becomes a Send
shortcut through this fixture.

The test mailbox keeps the original Write request version and adds a distinct
question version, which an older reader rejects. It rejects the wrong decision
kind, partial choices and unrecognized option positions. The test hook compares
the entire known input and resolves positions against its original question
order; only the fixed Other text can cross the test spool. Nothing enrolls this
hook from the ordinary App or the installer, and real question text does not
enter this qualification path.

## DEV-136 — Qualify the explicit native plan modes in the signed test app (ISL-40–41)

The fixed SyntheticQA plan uses the existing native plan renderer. It can
ask for either verified mode explicitly: Auto, or Review edits (`default`).
Feedback uses an owned native text field and a separate Send action; Return
leaves it as a draft. Preparing, hiding or reopening the plan does not answer.
Answer in terminal releases it without approval. Approve and feedback require
that the same plan still owns the visible presentation and that it fits.

The fixture request has its own mailbox version. An approval without a known
mode cannot leave Plan; a plan reply cannot authorize a Write or answer a
question. The separately signed test helper checks the known session, fixed
plan input and exact owner-only plan file within the disposable workspace.
It holds that directory and rejects a replaced file before replying, even if
its contents match. Only the two qualified session modes and fixed feedback
can cross this fixture. The ordinary App and installer do not enroll it.

## DEV-137 — Render the live qualification queue rather than mock waiting rows (NFR-I6)

The separately opted-in SyntheticQA App projects the current mailbox snapshot
into the existing ordered and bounded queue. Tool names come from the three
verified request kinds; no arbitrary hook payload enters the waiting list.
Only the oldest presented request retains decision controls, still tied to its
request ID, scope and presentation epoch. The Write, Question and Plan views
show the live position and fit only read-only waiting summaries in the body.
Space reserved for details and actions takes precedence over waiting rows.

The collapsed qualification count takes priority over Monitor readouts and
keeps the owned panel discoverable when the Monitor is idle. Clearing or
releasing the queue drops that signal. This uses the existing signed test
mailbox and does not add a production request source, hook or permission.

Before the App publishes a decision, the mailbox checks the actual oldest
request under the same queue lock used for qualification publication. A
stale presentation cannot answer a later request when an older one enters
before that write. A contended lock or incomplete inventory fails closed;
cooperating helper and reader binaries must use the same test protocol.

## DEV-138 — Bind the disposable Respond permit before CLI exec (EXP-I5, SEC-9)

Client identity alone is not consent. The fixed qualification launch is
bound to a private per-process and per-session record before the shell execs
the pinned CLI. A copied invocation settings file does not create that
binding. The callback checks the original directory, record identity and
bounded monotonic expiry again after a wait. The signed test witness only
observes the decision boundary; it never sends a response. Ordinary App and
installer registration remain unchanged.

## DEV-139 — Put verified Write behind a scoped packaged opt-in (ISL-20–25, SEC-9)

Connected does not start a permission reader by default. A separate volatile
Claude Write opt-in owns a different reader lease in the selected private
folder. Disconnecting, turning it off, changing the folder or quitting withdraws
that reader. An explicit user-run preparation command only makes private
settings for the pinned CLI and binds the live opted-in reader to the same
launch permit. The supported launch command is copied for manual execution;
neither application nor helper starts a terminal or agent, or edits shared
agent settings on this route.

The packaged callback requires the bound session, signed caller, current
Respond reader and supported Write input before publishing a request. Only
masked, bounded display fields cross the spool. The app writes a decision only
for the presented request and revalidated queue head; hidden or truncated Write
previews cannot approve. The callback again checks the original permit, live
owner and deadline before replying. This does not claim atomicity across the
CLI's later action. Leave questions, plans, unsupported envelopes and other
clients to the native prompts for ordinary data. A local qualification build
and fixed provider do not establish production release readiness.

For this preview, a target changed by whitespace/control normalization or
masking is ambiguous, and omitted content control bytes also make an
approval unsafe. Both are treated like a clipped preview: the final choice
stays in Terminal. Credential masking in displayed contents is labeled.

Xcode rebuilds both standalone helpers on every App build. A directory input
alone did not tell the prior incremental phase when a child Swift source
changed. The signed bundle must not retain an old permission producer while
its visible App and reader use the new source.

## DEV-140 — Retain only provably unchanged packaged Respond files for cleanup

A UUID filename or valid JSON alone does not establish that the product can
delete a file. The packaged Write producer marks each atomic publication with
a digest of its original bytes, file and directory identities, and its name
and role. Cleanup verifies that mark and the 24-hour age, uses the reader and
queue guards, and resumes a bounded directory scan at the next pass. It leaves
unmarked files from older builds, changed files, and settings of a still-running
launch. A new Write publication that cannot be marked is withheld so the CLI
keeps its native prompt. The mark is only cleanup evidence, not authentication
against the same user. Within a boot the elapsed clock also has to cross the
retention boundary, so a wall-clock jump cannot prune a new decision.

## DEV-141 — Scope the pinned Claude questionnaire to one tool and launch

Question launch commands use their own permit and mailbox kind. An old Write
launch cannot answer a question, and a question launch does not authorize
Write. The helper keeps the original question and label strings in memory.
The App reviews protected display data and submits selection positions;
reordering, guessing or substituting a masked label changes the native answer
and is not permitted. Preserve the option selection order; as in the pinned
CLI, append any Other text after the option labels. The panel only takes key focus when the user explicitly
edits an answer. Preview-based questions, annotations, ambiguous labels and
unrepresentable responses stay in the native questionnaire.

## DEV-142 — Bind ordinary plan review to one file and preserve native mode policy

A plan launch binds the conventional plans source under the same-user CLI
configuration root and its original directory identity. The helper holds the
raw file details in memory and publishes only a complete protected display
copy. A user can browse rendered Markdown, but must open the full protected
plan text before approving so formatting cannot silently omit details. It
verifies the path, file identity, revision and original bytes again
before sending the decision. A custom plans path, alias, unsupported display
or altered file keeps review in the terminal. The approval is not an atomic
lock on subsequent CLI access to the plan file.

The pinned CLI can present different approval menus for the same ExitPlanMode
callback; its callback carries no authoritative Auto capability. The signed
ordinary helper sends only the manual session mode or explicit feedback.
Other approval modes remain in the terminal, where the CLI applies its own
settings and policies. Existing Write and question launches are separate.

## DEV-143 — Apple Terminal TTY names require a live PTY generation

Bind the observed node identity to the SessionStart record for the verified
Apple Terminal process. Require it to agree with the live node when matching,
before selection dispatch and before reporting precise success. If identity
is missing, confused by multiple matches or has changed, use app-level
activation. This is a staged identity check, not an atomic native handoff or
a grant of Automation; Apple Terminal still needs an isolated real-tab test
and product consent before the App can send selection events.

## DEV-144 — Scope the waiting Jump chord to the queue head and its original CLI

A request ID or a session ID alone does not establish a terminal. The
keyboard-opened panel binds the waiting Jump chord only when the oldest
request's CLI generation matches a strictly earlier, active SessionStart
with a visible, trusted terminal. A newer start, different process or
queue head, loss of focus, or request expiry invalidates the action; legacy
records still follow their normal approval or app-level navigation paths.
Pointer-only expansion never captures this chord, and the chord never
answers a request.

## DEV-145 — Bind the review timeout to a single copied Claude launch

The Island stores the preferred wait separately from the active reader. Each
new Write, question or plan launch command carries its selected 30, 60 or
120 seconds. Older copied commands keep 60 seconds with a 75-second hook.
Every new preparation, including one run from an older command, binds the
identity and bytes of the generated private settings to one session and tool.
Its distinct callback entry requires a bound permit; the historical entry
keeps 60/75 for permits created before settings identity was recorded. The
callback validates the binding before publishing and rechecks it before
answering. The mailbox caps the review at the hook
deadline less five seconds and at the permit expiry. Turn expiry never emits
a permission decision; the original Claude prompt remains available.

## DEV-146 — Only the current Write editor can send a denial reason

The existing Deny action still needs no text. A separate reason editor
holds key focus only while editing an explicitly chosen Write request.
Canceling, losing key focus, closing the panel or changing the request
discards its draft.
Return is kept inside the editor. The panel and mailbox recheck the active
request and the bridge sends the protected reason only for a valid explicit
denial. No new hook or response format is needed.

## DEV-148 — Keep Codex CLI decisions in their native terminal

The pinned Bash callback is sufficient to signal a review step, but does
not bind the exact interpreter or scope of the operation the user would
approve. The opt-in copied command supplies a single scoped reminder hook
and binds it to the original signed process, running arguments and active
reader. Neither authorizing a different operation nor storing its command
is necessary to remind the user. The callback returns without sending a
verdict; the App can only show a short hint. Keep full Codex Respond open
until complete, trusted action data is available for the same request.

## DEV-149 — Remember approval arrival sounds independently of queue order

The panel remembers the verified request IDs it has presented until they
expire. A request displaced by a late older request can be presented again
without another arrival sound. Mute and unavailable displays still consume
the first opportunity. At capacity, keep the live entries and skip untracked
sounds until the skipped requests expire. This avoids replaying an untracked
request when space becomes available. Queue order and decision handling are
unchanged.

## DEV-150 — Bind approval sound suppression to the requesting terminal (ISL-63)

Foreground mute also applies to an approval when the current active start
identifies the same live CLI generation and its terminal is the exact
frontmost process. Missing or stale evidence keeps the sound enabled.
The decision uses the existing Connected records and foreground snapshot;
it does not activate a window, answer the request, or defer a muted sound.

## DEV-151 — Keep Dashboard reachable from constrained approvals (ISL-82)

When the Island cannot show its minimum review content, a packaged Write
replaces its unavailable Allow action with Open Dashboard. A packaged Plan
replaces its plan choices with Open Dashboard in the same fixed row as
Answer in terminal and Collapse, leaving room for the summary. Opening
Dashboard sends no decision; it keeps the request pending. The existing
Question fallback uses the same recovery route.

## DEV-152 — Arm decision controls before they accept input (ISL-22, ISL-30, ISL-41)

The Island opens itself for a new request and accepts the first click, and
the next head appears where the previous one was answered. A double-click,
or a press that started before the new controls appeared, could therefore
decide a request the user never saw; the same applied when Review full plan
became Approve and review edits, or Prepare answers became Send answers, in
place. Each visible decision surface (presentation, stage and whether its
deciding controls fit the panel) now arms for the user's double-click
interval, bounded to 0.5–1.5 s. Allow, Deny, plan
approval or feedback and sending answers or a denial reason are disabled
until then, and the controller accepts them only when the triggering press
or key began after arming. A rapid click series is dated from its first
press. An accessibility action without a recent event uses the current
time. Answer in terminal and Collapse stay immediate, because returning a
request to the native prompt is always safe.

## DEV-153 — Working means a turn in progress; reconcile hover after layout (ISL-4, ISL-60)

The collapsed Island treated every Monitor card as work, including sessions
waiting for a reply (up to 30 minutes) and Connected sessions that had only
started. The spinner and both ears therefore stayed on long after work
stopped. Only a turn in progress now makes the Island Working: a running
card, or a waiting card whose turn has not ended (a silent tool call or a
permission prompt). Waiting for a reply and idle Connected sessions do not,
and the collapsed count and agent dots cover the working sessions; the
expanded Monitor still lists every live card. With nothing in progress the
collapsed Island is hidden, as ISL-4 specifies; ⌃⌥Space still opens it while the shortcut setting is on. Separately, a panel that shrank away from a
still pointer (collapse, Jump) received no mouse-exit event, so its hover
pause kept the next Done/Failed banner on screen indefinitely. After each
layout the controller now drops a hover whose panel no longer contains the
pointer and resumes a paused banner timer. The containment test includes the
panel's top edge, where a pointer pushed against the menu bar rests. A
collapsed Codex reminder shows the attention mark and a count of one.

## DEV-154 — Keep waiting requests visible in full screen (ISL-86)

DEV-125 used `fullScreenPrimary` for every collapsed panel when the optional
full-screen setting is on, which also hid a collapsed panel with a waiting
request or Codex reminder. SPEC §19.3 keeps Needs you in full screen, and a
hidden request could only time out to the terminal. A collapsed panel with a
waiting request now uses `fullScreenAuxiliary`; activity and result banners
still stay out. In the Monitor, the empty Needs you filter now says "No
pending requests" when Connected, the Codex readout label is localized, and
"Terminal unavailable" clears when the Island closes and no longer appears
for a ⌘-click on a card that has no indexed session.

## DEV-155 — Installer status and uninstall survive a second App copy or a deleted backup (IN-2, IN-5, IN-6)

`adb-hooks status` compared the stable links with the running copy's own
helpers. Running it from a second copy of the App (a download next to the
installed one) published an error status without an installation ID, and
the event bridge then dropped every callback until status ran again from the
original copy. Status now compares the links with the targets the last
confirmed install recorded and requires both to resolve to executable files;
a deleted original still reports an error and install repairs the links.
Uninstall refused to proceed when the user had deleted the config backup,
leaving the hooks registered and reinstall a no-op. It now removes only the
owned entries, as it already did after intervening edits, and says that the
backup is missing. Confirmed install and uninstall print the remaining steps:
sessions already running may need a restart (agent reload behavior is not
claimed), connect the folder in Settings, and uninstall or reinstall when the
App moves. Status requires both stable links to name regular executable files
directly, like the running copy's own helper check.

Spool expiry stays with the App (FR-001 §5.3, SPEC §19.2): while the App is
not connected, lifecycle records remain until it next connects and prunes.
Uninstalling every agent leaves the private folder for the user to remove.

## DEV-156 — Register Claude permission notices and turn ends as lifecycle callbacks (EXP-I1, ISL-4, ISL-60)

EXP-I1 on Claude Code CLI 2.1.337 observed a non-blocking `Notification`
with `notification_type: "permission_prompt"` whenever the CLI showed its own
permission prompt, `Stop` at the end of each turn and `StopFailure` after an
API error. The shared Claude registration adds these three callbacks. The
bridge keeps only the event kind, session ID and time; idle and other
notifications produce no record. Start and end remain the only lifecycle
boundaries, so terminal hints and recovery are unchanged. A registration
made by an earlier installer keeps working: status stays installed and
reports that a confirmed reinstall would add the new callbacks, and install
adds only the missing entries. None of the callbacks blocks, prints or
answers; the CLI keeps its native prompt. Because choosing No or pressing
Escape produces no later callback, the App must not treat a notice as
pending once the indexed transcript records newer activity. A notice keeps the
turn in progress for Connected state. An App copy older than this change
counts the new records as skipped hook records and removes them. Uninstall
rebuilds the registration that is actually present, so a file written by an
earlier three-callback installer is still restored byte for byte. Only the
versions named here were tested; whether older CLI versions accept the new
callback names is unverified.

## DEV-157 — Register Copilot permission notices and turn ends; accept its lazy start (EXP-I1, ISL-4, ISL-60)

EXP-I1 on Copilot CLI 1.0.89 observed `notification` with
`notification_type: "permission_prompt"` before the CLI's own permission
prompt and `agentStop` at the end of each turn. The Copilot registration adds
both, with the same meaning and privacy limits as Claude Code's `Notification`
and `Stop` (DEV-156). `errorOccurred` is not registered: it repeats for each
retry, always as recoverable, and does not end the turn.

Copilot reports `sessionStart` about 20 ms after the first prompt of a new or
resumed session. A Copilot start no more than 5 seconds after a prompt,
with no end between them, therefore keeps that prompt as the session's latest
activity in any arrival order; it is still the lifecycle boundary that
supplies terminal evidence. Session journals also keep that prompt unless an
end follows it, so recovery after an App restart gives the same state. Claude Code reports its start at launch, so its
ordering is unchanged.

## DEV-158 — Needs you and an immediate Done from Connected notices and turn ends (ISL-4, ISL-6, ISL-60)

A Connected permission notice newer than the session's latest indexed
activity makes the card Needs you: it sorts first, appears under the Needs
you filter, counts with pending requests in the orange collapsed mark and
keeps the Island visible in full screen. The terminal keeps its own prompt.
Because choosing No or pressing Escape sends no later callback, any newer
indexed activity (the tool result, the denial or the interruption) clears it;
an unindexed session has nothing to clear it, so its notice expires after 10
minutes. Each new notice plays the approval tone once, muted like other
sounds when its terminal is frontmost; a notice already older than 15
seconds when it first appears, such as one replayed at launch, is silent.

A notice stays Needs you only while the index still shows the turn live or
the notice is fresh, so a CLI that exits at its own prompt does not leave it
behind. Agents append bookkeeping records right after a callback (Claude
Code's stop summary, Copilot CLI's hook end) and Codex CLI writes its
end-of-turn record after `Stop` (5–13 ms later in EXP-I1), so a notice or
turn end covers indexed activity up to half a second after it, shorter than a
person answering the prompt.

A Connected turn end (`Stop`, `agentStop`) that covers the indexed activity
ends the turn at once: the card becomes a reply wait and leaves Working. A
Done banner needs the same proof as an indexed Done (the turn was seen live,
or a coalesced newer prompt) plus the index's own end-of-turn record, which
the index now exposes for a running row together with that turn's reply.
The banner then appears without the silence window, with the turn's readout,
and the index's later confirmation of the same prompt does not announce it
again. A stop after a newer Connected prompt does not finish the indexed
turn. If another Stop hook blocks the end and the same prompt keeps working
(new indexed work, or a later end-of-turn record, after the announced stop),
the early Done is withdrawn and the real end is announced. A hook that only
delays the CLI's own bookkeeping line does not withdraw it. `StopFailure`
marks a running card Failed; the Failed banner still comes from the index.
Without Connected events nothing changes. The expanded ear shows "N running
· M need you"; running excludes sessions that need the user, and the Running
filter now lists the same turns in progress. Settings names an installation
made by an earlier installer and offers its install command.

## DEV-159 — Connected for Codex CLI through the shared hooks file (EXP-I1, ISL-4, ISL-60, IN-6) — approved by the product owner

The phase goal is an Island connected to Claude Code, Copilot CLI and Codex
CLI. EXP-I1 on Codex CLI 0.174.0 ([report](reports/M6-CODEX-LIFECYCLE-EVENTS.md))
found reliable non-blocking `SessionStart`, `UserPromptSubmit`, `Stop` and
`Interrupt` callbacks with `session_id`, the same ID as the indexed session.
The user-run installer gains a third agent: it registers these four in
`~/.codex/hooks.json` with the Claude Code entry shape, only when `~/.codex`
exists, and records ownership, backup and exact restore as for the other
agents. Groups are appended after the user's own, so the trust keys Codex
derives from group positions stay valid for existing hooks; Codex asks the
user to trust the new ones at its next start, and the installer says so.
The installer never writes Codex trust state.

`Interrupt` (Escape) ends the turn like `Stop`; without the index's
end-of-turn record no Done appears. `SessionEnd` is not registered because
it is missing on `/exit` and can carry an older session ID. `PermissionRequest`
is not registered: EXP-I2 covered one CLI invocation, not every client that
reads this file, so Codex keeps index-based approval inference and the
explicit reminder launch.

Codex sends no reliable session end, so a Codex connection stops being active
30 minutes after its last callback, as an indexed reply wait does; a new
prompt makes it active again. A single turn longer than 30 minutes without a
callback loses its connection until `Stop` arrives: the index still shows it
as Working, but its terminal hint and Jump are unavailable meanwhile. The Codex
desktop app's bundled backend can read the same personal file (EXP-I5).
Whether it runs these hooks is untested; an event from a process that
identifies itself as the desktop app (`__CFBundleIdentifier`) is ignored, so
the desktop app stays Observe. That filter depends on the backend inheriting
the bundle identifier, which is also untested. Other hosts of the Codex
backend, such as an editor extension, identify as their editor and are not
filtered; they are untested too.

Mixed App versions: the status lists Codex only while the installer holds a
Codex receipt (so an unrelated or unreadable `~/.codex/hooks.json` is not
listed), and the App treats a missing row as not installed, so an App copy or
helper from before Codex support keeps working until Codex is installed. After Codex is
installed, such an older copy rejects the status (its events are dropped) and
its own installer can rewrite the status without Codex or, when uninstalling
its last agent, remove the shared helper links that the Codex entries use.
Running install again from the current App repairs both; older binaries cannot
be changed. `install --all` and `uninstall --all` skip an agent whose hook file
cannot be changed safely (for example a symlink) and exit with status 1 after
handling the others (also when the user then declines to apply them).

Not verified: Codex versions before 0.173.0 (0.173.0 accepted `Interrupt`);
`CODEX_HOME` (the installer always uses `~/.codex`); and, on 0.173.0, whether
the reminder launch's `-c hooks=` declaration coexists with these trusted
entries. On 0.174.0 both run in one session (DEV-160). The end-to-end run used the installer-written entries with only the
helper path made absolute; hooks are on by default in 0.174.0 and no extra
setting was needed. Uninstall leaves Codex's own trust entries in
`config.toml`; they name hashes of entries that no longer exist.

This extends the installer's listed personal hook entries (AGENTS.md hard
rule; SPEC §19.2). The product owner approved it on 2026-12-06 (#129).

## DEV-160 — Codex reminders for verified builds, with a plain fallback (EXP-I2, EXP-I5)

The reminder launch named one Homebrew Caskroom path and accepted one exact
signed image, so upgrading Codex from 0.173.0 to 0.174.0 left the copied
command failing on a missing file. It now runs Homebrew's stable link
`/opt/homebrew/bin/codex` and accepts a list of verified builds, each pinned by
version and code-directory hash. The live-process and argument binding is
unchanged, so the signed image behind the link must still be one of them.

0.174.0 was verified like 0.173.0, in an isolated `CODEX_HOME` with the real
CLI, a disposable workspace and test-only callbacks
([report](reports/M6-CODEX-CLI-PERMISSION-FALLBACK.md#01740)). The checks
covered: the declaration's trust hash, the callback fields, a native question
after empty output and after a timeout with nothing run before an answer, the
direct-parent process and its arguments, and coexistence with trusted
`hooks.json` entries. Add a build only after repeating these checks on its
exact binary.

When preparation fails, the copied command prints a short message and starts
Homebrew's `/opt/homebrew/bin/codex` without the session declaration. The
message names an unverified build separately; other failures (an App that is
not running or has reminders off, or a command already used) share one
message. This is a plain launch with the user's settings: no reminder callback
runs, so nothing is approved or blocked; the user's own `hooks.json` entries,
including DEV-159's Connected entries, still run. Without a Homebrew Codex
the launch fails as before. Settings lists the verified versions.


## DEV-161 — Install hooks from Settings with folder grants (IN-2, IN-5, IN-6) — approved by the product owner

Connecting the Island required running `adb-hooks` in Terminal. The product
owner approved, on 2026-12-06, Install, Update, Repair and Uninstall buttons in
Settings › Island that run the same installer in-process. This relaxes the hard
rule that the App never runs the installer, and only in this way:

- The installer code moved into the library `ADHooksKit`, which the user-run
  `adb-hooks` and the App both link. The agent-invoked `adb-hook` does not.
- The App writes only after an explicit click, a preview and a confirmation.
  The preview lists each hook entry and hook file the action adds or removes
  and each helper link an install creates or repairs. As in the CLI, it does
  not list the folders the installer creates or removes, the two helper links
  the last uninstall removes, the installer lock file, backups, receipts or
  status records. Cancel is the
  Escape action and no button responds to Return. Never automatically, in the
  background or as a child process. The one earlier write is creating the empty
  private `~/.agent-dashboard` that the user names in a save panel.
- No entitlement is added. The App writes only in folders the user granted in a
  system panel: `~/.agent-dashboard`, plus the agent's profile (`~/.claude`,
  `~/.copilot` or `~/.codex`). Agent-folder grants are security-scoped
  bookmarks accessed only during an operation, at their exact paths. The
  `~/.agent-dashboard` grant is also held while the Island is connected, as
  the `island` grant was. A folder chosen in a panel stays accessible until
  the App quits, as for any panel selection. After a successful uninstall the
  App forgets that agent folder's grant.
- The App opens each folder directly at its exact path (`BridgeInstallRoots.selected`):
  a symlinked folder or a path through a symlinked ancestor is refused, as the
  CLI's walk from `/` refuses it, and so is a home folder not owned by the
  user or writable by group or others. It never creates `~/.agent-dashboard` by itself;
  when it does not exist, a save panel authorizes creating exactly that folder,
  and if macOS refuses the name the sheet offers a Terminal command instead.
  Agent folders the App has no grant for are read through its existing
  read-only exception, so the status of other agents stays correct. A probe
  signed with the App's entitlements could read the metadata of the home
  folder, of folders it had no grant for and of another App copy's helpers,
  so the status does not report another copy's working links as broken.
- Every installer guarantee is unchanged: receipts, revocation first, backups,
  the bytes/mode/inode check between preview and write, the installer lock,
  link repair, exact restore and the status rules of DEV-155 and DEV-159.
  The CLI's output is unchanged, except that a refused folder or file access
  reported as `denied` now prints "Permission was refused; inspect status and
  the private backup before retrying." An uninstall can be refused after it
  withdrew its receipt, so the message keeps the backup advice.
- After an install, the App connects through the `~/.agent-dashboard` grant, so
  choosing the `island` folder is no longer needed. A legacy `island` grant
  keeps working.
- A translocated App is refused, because its helper links would break. DEV-164
  extends this to an App on a read-only volume.

Verified on 2026-12-06 by the product owner with a signed Release candidate
(Developer ID, unchanged entitlements), installing all three agents:

- The save panel accepted `.agent-dashboard` and the App created it (0700).
- The open panels opened inside the hidden agent folders.
- Writes into `~/.claude`, `~/.copilot` and `~/.codex` succeeded although the
  App also holds its read-only exception for them.
- Both links in `~/.agent-dashboard/bin` were created.
- Every file, folder and link the App writes carries `com.apple.quarantine`,
  and the hooks still ran: the CLIs execute the App's signed helper through
  the link.
- The App connected without choosing the `island` folder, and the grants
  survived a relaunch.

A file the App restores on uninstall has the original bytes but keeps the
quarantine attribute. An install refused because an earlier uninstall did not
finish says to choose Uninstall first. Not verified on a real profile: an
in-App uninstall (covered by unit tests) and the refusal of a translocated
launch.

## DEV-162 — When macOS declines a Jump activation, open the app like a Dock click (ISL-50, ISL-55) — approved by the product owner

Since cooperative app activation, an activation request is only a request,
and only the active app can yield to another. The Island's non-activating
panel never makes Agent Dashboard active. On the product owner's Mac, a first
Jump to Apple Terminal while Terminal was not the active app showed "Terminal
unavailable" and a second click worked. The diagnostics confirmed the cause:
6 of 8 requests activated Terminal at once, and 2 were declined outright
(`activate` returned false); a plain retry was declined too.

Jump still asks the recorded instance first, with this App as the activation
source. When that is declined, or not confirmed within 0.5 s, it opens the
running app through NSWorkspace, which performs the cooperative activation,
and confirms the result for up to 1 s. This is more than activation, and the
product owner approved it on 2026-12-06 as equivalent to clicking the app's
Dock icon:

- The system also sends the app its default reopen event. By AppKit
  convention, not tested here, a terminal whose windows are all minimized
  restores one, and a terminal with no regular window (for example a session
  only in a quick-terminal or hotkey window) may open a new window. This
  applies to any recorded terminal or editor.
- LaunchServices chooses which running instance answers when several share
  a bundle. Success is reported only if the verified instance (PID and start
  time) answered and became frontmost. Otherwise the pointer panel and
  banners report unavailable, even if another window came forward, and a
  keyboard-opened panel closes.
- The exact instance is rechecked first, but if it quits in the few
  milliseconds before the open, LaunchServices can start that app again, with
  its own startup behaviour. The App never starts an agent. The pointer panel
  and banners then report unavailable; a keyboard-opened panel closes.
- The fallback runs only while the caller's current-intent check (the
  router's, or the banner's own) still holds.
  A request already sent to NSWorkspace cannot be recalled.

This refines DEV-120's "activates the app only" for the fallback, and replaces
the earlier "only activate this instance" stance. The App sends no Apple
event itself, and precise Jump is unchanged. The owner verified that a
declined first request now reaches Terminal on the same click.

The log records only the attempt number, whether the request was accepted,
whether the open failed (NSWorkspace returned an error, or the app had no
bundle URL), whether focus was confirmed and the
elapsed milliseconds (category `island-jump` under the App's bundle
identifier).

## DEV-163 — Scope of the first Island release (0.2.0) — approved by the product owner

On 2026-12-06 the product owner decided that 0.2.0, the first release with the
Island, waits for the open M6 gates instead of shipping them as known limits,
with these exceptions:

- **Hardware this Mac lacks.** The test Mac is a 13″ MacBook Air (notched,
  60 Hz) with one external display. Notch alignment on 14″ and 16″ MacBook Pro
  models, their 1512×982 and 1728×1117 sizes, and physical 1024×640 and
  1280×800 panels are untested on real hardware. For 14″ and 16″ notch
  alignment the only evidence is the modelled geometry tests. The small sizes
  also ran as real display modes of the 13″ panel
  ([native evidence](reports/M6-NATIVE-0.2.0.md)). ProMotion refresh rates are
  untested. These gaps do not block the release.
- **ISL-51, editors.** Jump to a VS Code-family editor activates the recorded
  running editor, with the DEV-162 fallback, and sends no folder URL. A folder
  URL delivered in the same quit race would hand the folder to a replacement
  editor process ([M6-EDITOR-URL-BOUNDARY](reports/M6-EDITOR-URL-BOUNDARY.md)).
  The folder part of ISL-51 is deferred.
- **ISL-65, local notifications (#111)**, are deferred to a later release.
- **Clean-account first launch (§15.5)** is not run for 0.2.0. The isolated
  SyntheticQA build, a separate build whose Island default differs, gives
  partial evidence only; the release record lists clean-account first launch
  as unverified.
- **Apple Pinyin in the Island's text fields** (the question's Other answer and
  the deny reason) is not run for 0.2.0; the product owner waived it on
  2026-12-06. The case stays open, and the input rules in AGENTS.md are
  unchanged. The ABC lane for the question passed
  ([native evidence](reports/M6-NATIVE-0.2.0.md)); it is not part of this
  exception.
- **ABC in the deny-reason field** is not run for 0.2.0; the product owner
  waived it on 2026-12-06. Only a Claude Respond Write request offers the
  field, and the developer fixture cannot present one. The question's Other
  answer uses the same native field type and passed the ABC lane. The case
  stays open.

The Island stays on by default. Precise Jump (Apple Events), Codex Respond,
EXP-I7/EXP-I8 and P2 items are outside this release, as before.

## DEV-164 — Refuse hook actions from a mounted disk image too (IN-2, IN-6)

During the 0.2.0 release check, the product owner opened the notarized App
directly from its downloaded disk image and clicked Repair. macOS did not
translocate the App: for the notarized image the Gatekeeper log reported
`XProtectShouldTranslocateDMG = 0`. The translocation guard therefore did not
apply, and the confirmed repair pointed the stable links into `/Volumes/…`,
where they break once the image is ejected.

The App now treats a copy on a read-only volume like a translocated one.
Install, Update, Repair and Uninstall in Settings › Island say "Move Agent
Dashboard to the Applications folder, open it from there, and try again." and
change nothing. The check reads the volume's read-only flag
(`volumeIsReadOnly`). A mounted disk image is read-only; the startup volume,
`/Applications` and `/private/tmp` report writable on this Mac. Writable
external drives and network shares are still accepted. Uninstall is refused
too, for one consistent message, although it creates no links.

The user-run `adb-hooks` is unchanged, and so is Settings › Island › Use
Terminal: an install command copied from a mounted image or a translocated
copy still names the helpers there, as before. After an install the command
says to install again from the new location when the App moves.

0.2.0 ships as build 6 with this fix. Build 5 was not published.

## DEV-165 — Stop reading session columns that are never written (§6, §10.3, SEC-8) — approved by the product owner

A 0.2.0 code review found reads of two `sessions` columns that no product
code has ever written. On 2026-12-07 the product owner chose to remove only
the dead code: the columns and tables stay, there is no migration, and §6
marks them.

- **`latest_summary` and `first_prompt`** came from the M0 schema. No product
  code has ever written them; only tests set `latest_summary`. Overview read
  `latest_summary` ahead of summary events, and secret redaction scrubbed both
  columns. The Overview now takes the latest summary from the session's
  summary events (§10.3), and redaction covers `title` and `user_title`.
  Titles still read the first eligible prompt event (§10.1), so
  `first_prompt` stays a `title_source` value only.
- **`session_keywords` stays in use.** Only development builds made before
  0.1.0 was merged wrote it; live topics removed that writer before the
  merge, so no 0.1.0 or later build writes it. Overview still shows those
  labels when literal search can retrieve the session, until its topics
  refresh, and the topic refresh and clear paths still delete them. Indexes
  those development builds created keep their chips, and no data is lost.

An older build that opens an index from this build sees `NULL` in both
columns, as it always did.

The same review removed code that nothing used:

- `IndexSecretMasker.approvalText` and `approvalArguments` repeated
  `SecretMasker`. Island callers now use `SecretMasker` directly; masking is
  unchanged.
- `DashboardModel.usageStore` repeated `store`.
- `UsageStore.menuBarThroughput(now:)` repeated
  `menuBarThroughputReading(now:)`, which the menu bar uses.
- `updateSourceBookmark` is now internal, used only by tests. The App renews
  access through `renewSourceAccess`, which also checks the folder's identity.

This entry and other open PRs from the same review each append a numbered
entry here. If they merge in a different order, keep every entry and
renumber.

## DEV-166 — Skip up-to-date files when a hint names an unknown path (FR-SRC-2, FR-STO-1, ADP-3)

While watching, a file hint for a path the index did not know made the
indexer run discovery and then re-import every known file of the source.
Codex appends each prompt to `history.jsonl` at the root of its folder, and
discovery never returns that file, so every prompt reopened every Codex
transcript: about 900 files on the development Mac. Each reopened file was
also registered again with a no-op upsert. SQLite counts that as a change,
so observers of `source_files` re-fetched once per file.

The watcher now handles three cases:

- **Rescan** (lost, coalesced or ambiguous events, more than 256 pending
  hints, or a user rescan or replay): unchanged. Discovery, then a pass over
  every known file.
- **Hint for an unknown path:** discovery still runs, because only discovery
  authorizes a file. The pass imports the files discovery newly returned, the
  hinted files, and known files that a reset, an older parser or a failed
  import left behind. It still archives indexed transcripts that discovery no
  longer returns and that are confirmed missing, and still records the scan
  time. Known files that are already up to date are skipped; the old pass
  only reopened them and read nothing.
- **Hint for a known path:** unchanged. Only the hinted files are read.

`upsertFile` with no checkpoint now answers from a read when the row exists
with the same role and the source is not removed. A new file, a role change,
a removed source and any call with a checkpoint still take the write path.
The `topics_file_role` trigger fires only on a real role change, so skipping
the no-op update loses no topic job.

The event writer shares one JSON encoder, one decoder and one sorted-keys
encoder for tool actions instead of creating them for every record. The
output is unchanged.

Trade-offs:

- A known file deleted after discovery but before the pass is archived by
  its own deletion event rather than by this pass.
- A hint for a path discovery never returns, such as Codex `history.jsonl`,
  still runs discovery on every write: it lists directories but reopens no
  up-to-date file. Settings shows "Finding session files…" and then the size
  of that pass, which can be "Files checked: 0 of 0". Skipping that discovery
  needs an adapter rule that rejects such paths up front; it is deferred, as
  is narrowing directory events.
- Files that stay withheld (an expired archive or a session exclusion) keep a
  reset parser version, and so do files whose decoder state index redaction
  drops. Every discovery pass still rereads them, as every full pass did
  before.

No App changes.

## DEV-167 — Fold a session's per-line records into one upsert per batch (ADP-3, NFR-3)

The Claude decoder emits a session record for almost every line. Each one ran
the full sessions upsert and, for Claude and Codex, the parent-link update. A
writer batch now folds each run of records for one session into the run's
first slot before saving (`AgentStore.coalescingSessionRuns`). The stored rows
do not change:

- A record joins the latest run for its session only when the fields the
  upsert replaces agree: source, file, environment and the reference-only
  flag. It must also name the same parent, because a resolved parent link is
  never replaced. For agents other than Claude and Codex, a record that names a
  parent never folds: saving such a parent does not resolve a waiting child,
  so the child's own later record has to stay in place.
- Session ids, parents and environments are compared by their bytes, as
  SQLite compares them. Swift's string equality treats canonically equivalent
  spellings, such as NFC and NFD, as one string, so it would fold two rows
  into one. Claude prompt-history ids contain the recorded project path
  unchanged, so two spellings of one folder are two rows.
- The merge mirrors the upsert. Later non-null values win; the earliest start
  and the latest event are kept; an unknown status keeps the earlier one; the
  context window, usage and model move only with a record that has usage; a
  reference-only run keeps its first record.
- Records saved between folded ones read only the row's id, file and archive
  state, which the run's first record already settles, and its project, which
  the upsert never writes. The triggers on sessions fire on insert and on
  file, archive and project changes, which happen at the same point as before.
  Exclusion and archive screening still see every record.

A store test saves one batch folded and the same records one at a time, with
a file and its identity, and compares every stored session column, byte for
byte, and the resolved parent. It includes ids that differ only in Unicode
normalization, and a session that names its parent in only some records.
Nine deliberate faults in the fold each fail it.

A temporary local harness (not committed) imported 100 synthetic Claude files
of 2,000 short lines each (68 MB) with a release build and a full rescan.
With and without the fold, the stored sessions, events and tokens were the
same. In four interleaved pairs the import took a median 24.6 s with the fold
and 28.0 s without it, and the fold was faster in every pair. The machine was
busy and the lines are short, so these numbers are indicative and not
comparable with NFR-3. The NFR-3 benchmark (`firstIndexFromSyntheticCorpus`)
was not run: `Tools/synthgen` cannot read the App's source registry from the
developer shell.

## DEV-168 — Render sessions and transcripts without repeating work (NFR-2, NFR-9)

The 0.2.0 review found work that SwiftUI bodies repeated on every render:

- **Transcript text.** Each transcript row masked its text, split code
  blocks and parsed Markdown in its body. Bodies run again when the window
  gains or loses focus, when settings change and on live updates. Parsing
  alone takes about 2 ms for 4 KB and 12 ms for 40 KB of Markdown on the
  development Mac. Rows now take their rendering from an in-memory cache keyed
  by the exact text and the two masking settings. It holds up to 1,024 texts
  or 8 MB of source text, and macOS can evict it under memory pressure. A
  revealed original is parsed on demand and never cached. Neither is a tool
  input or output read on request from its source file or the output archive:
  those views drop such bodies when they close (DEV-071). Every change that
  resets the session list, including display masking, index redaction and
  thinking settings, also empties the cache.
- **Session lookups.** The search results built a dictionary of every
  session on each render, and the selected session was found by scanning the
  visible list. The model now builds both lookups once per list update.
- **Highlighted match.** Each transcript row looked up the highlighted
  match's row by scanning the page's tool results. The lookup now runs once
  per render.

Fixing the lookups also removed a crash. `SessionKey` compares native ids as
Swift strings, which treat canonically equivalent spellings (NFC and NFD) as
one key, while the index keeps both as separate sessions. Claude
prompt-history sessions are keyed by the recorded project path, unchanged.
With both spellings in the list, `Dictionary(uniqueKeysWithValues:)` in the
search results and in the project-grouped list trapped.

Keeping the first session in those dictionaries only traded the crash for
wrong rows: the second session's search hit showed the first session's title,
a grouped list showed the first session twice, and selecting the second could
open the first, because SwiftUI row and view identity used the same key (the
detail view and its tasks were not restarted). The review of this change
asked for byte-wise identity, so the lookups, grouping and selection tell the
two sessions apart:

- **`ExactSessionKey` (ADCore).** A small wrapper that compares the agent and
  the UTF-8 bytes of the native id, following the byte comparisons used
  elsewhere in the package. `key.exact` wraps a key, and
  `keyedByExactID()` indexes `Identifiable` items by it. Byte-identical
  duplicates, which the index cannot hold, keep the first item rather than
  trapping.
- **`SessionKey` is unchanged.** Island matching and every other subsystem
  still compare it as Swift strings. Only the paths below use the exact
  identity. The wrapped key keeps its original bytes, so a selection set from
  the second session's row still finds the second session.
- **Where it applies.** The model's session and visible-session lookups, the
  selected session and its search hit, the search result pairing, project
  membership in `SessionProjectGrouping`, the grouped and ungrouped rows, the
  list's row tags and selection, the detail view's identity and its
  per-session tasks, and the sessions list on the Projects page.
- **Change notification.** The `@Observable` macro's setter notifies SwiftUI
  only when the new value differs from the old one under `==`. With a stored
  `SessionKey?`, selecting the second twin right after the first stored the
  second's bytes but notified nothing, so the detail kept showing the first
  session until something else redrew the window (the first fix missed this;
  the independent re-review reproduced it). The model now stores the selection
  as an `ExactSessionKey?` and `selectedSessionID` is a computed property over
  it with the same type, so the notification compares bytes. The same applies
  to `SessionSearchHit`: its `==`, which `SessionSearchResults` and the
  search state use to decide whether a page changed, compares the id by
  bytes. The model's other stored properties that hold session keys are the
  session lists of `SessionListItem`, which is not `Equatable`, so every
  assignment notifies. The Island's controller and monitor keep `SessionKey`
  comparison on purpose and were not changed.
- **Tests.** The package tests cover the identity, the lookup, the grouping,
  the search pairing and the page comparison with synthetic twins. Two
  `SmokeTests` use a SyntheticQA-only fixture
  (`AGENTDASH_SYNTHETIC_NORMALIZATION_TWINS`, "Composed twin" and "Decomposed
  twin" with ids that differ only by normalization, plus an ordinary session):
  each twin opens its own title and transcript when reached from an ordinary
  row, and when switching directly from one twin to the other. Without the
  stored exact selection, the direct switch fails and the other passes.
- **Not covered.** Island and the synthetic benchmark fixtures keep
  `SessionKey` equality. The grouped list with twins, the Projects page list
  and keyboard navigation between the twin rows have no UI test.

Deferred from the same review:

- **Usage chart hover.** Moving across buckets recomputes every series,
  because the hover rule is a chart mark. Avoiding that means restructuring
  the chart and comparing it visually.
- **Projects on the Usage tab.** Selecting a project restarts the one
  observation that reads the project list, its totals and the chart. Splitting
  it changes how totals and the chart are matched to the selection.
- **Clock locale.** With a 12- or 24-hour preference, every formatted time
  builds a locale. Few are on screen at once.
- **Cost labels.** The five cost labels (sessions, projects, menu bar, usage
  and Island) already share `formattedMicroUSD`. They differ in layout and
  wording, so merging them would change visible text. They also differ in
  when they show "Unpriced"; that is a product decision, not a refactor.
- **Main window body.** Splitting the single body into narrower views is a
  larger refactor.

## DEV-169 — Read permission requests on change, not every 40 ms (NFR-7, NFR-I1)

While a permission lane was selected (Respond, the Codex shell reminder or
the developer fixture), the Island feed read the lane's request folder every
40 ms: a lease and heartbeat check, a listing of up to 129 names, and a read
and decode of every request. The 0.2.0 review found this idle work, which
NFR-7 rules out.

The feed now reads the folder only:

- **When its entries change.** A dispatch source watches the lane's request
  folder, as `IslandSpool.changes()` already watches the event folders.
  Requests are published by renaming a complete temporary file and removed by
  unlinking, so a listed name always has complete content.
- **When the list can change without a file changing.** That is the earliest
  start or expiry among the lane's requests, and while a request is listed,
  the moment the reader's heartbeat would turn stale
  (`IslandPermissionMailbox.inventory`). A stale heartbeat drops every listed
  request. A Respond or fixture hook then removes its request, which the watch
  sees, but a Codex notice stays in its slot, so it could otherwise stay on
  screen for the rest of its six seconds. The heartbeat is rewritten every two
  seconds, so this adds a read about every four seconds while a request is on
  screen, and none while the list is empty.
- **Half a second later while the reader's heartbeat is stale**, for example
  just after the Mac wakes. The reader rewrites its heartbeat every two
  seconds, which changes no request file.

If the request folder itself is replaced, the feed ends with `changed`, as it
did when a read failed. The App handles any feed error the same way
(`App/IslandIntegration.swift`): it turns Respond and the Codex shell
reminder off, ends the permission review and shows the Island as unavailable.
It does not restart the feed from that error path. The feed starts again only
after a user action (a toggle, a folder choice, disconnect, reveal) or a change
of host or activation.

One owner reads the folder. The lifecycle reports used to list the request
folder on their own, so a report and the folder watch could disagree. While
the reader's heartbeat was stale, a report published an empty list, but the
watch still held the list it had read and had no recheck armed for the moment
the heartbeat would come back. If the heartbeat recovered before the watch's
next deadline, the watch read the list it already held, saw no change and
refreshed nothing, so a request that was still valid stayed hidden until it
expired. The re-review of `2b5d936` reproduced this with a Codex notice: still
hidden 3 s after recovery, about 1 s before its expiry. Now the watch and the
reports read through one object (`PermissionWatch` in `IslandBridgeFeed`). It
keeps the last list read by either and the next recheck, and each read
replaces both. Whichever path reads last, the recheck follows that read, so
while the heartbeat is stale it is half a second away. The watch also
refreshes when its read differs from the last read by either path. A report
still lists nothing while the heartbeat is stale, so nothing is shown that the
hook could not answer, and no request is answered, approved or hidden any
differently. The feed tests cover the case for a Codex notice and a fixture
request, and a request whose start is a moment away appearing at its start
without any file change. That second test fails if the per-file check in
`inventory` uses `isCurrent(at:)` instead of `valid`, which would drop such a
request with no recheck at its start.

The folder is watched before the feed first reads it: the dispatch source
registers when `resume()` returns, and the first read waits for the stream's
first value, which comes after that. On the development Mac, a file created
right after `resume()` was always signalled (1,000 runs) and one created
before it never was (200 runs). `IslandBridgeFeed.permissionReadProbe`, a
task-local value only tests set, sees the reads of the folder that the watch
and the reports make; answering a request also reads it, after a person's
choice. The feed tests use it to check that an idle lane is read by neither,
across the reader's two-second pulse, and that a request published right after
the watch's first read causes another watch read. Reports can't show that,
because each report lists the requests itself.

On the development Mac, a published request reached the feed's report in a
median 6.6 ms (p95 9.4 ms, 20 runs) instead of 46 ms, and a removed request
cleared in 2.8 ms instead of 41 ms. NFR-I1 allows 300 ms.

The deadline sleeps on the monotonic clock for the wall-clock interval, like
the existing event-expiry timer. If the wall clock jumps, an expired request
can stay on screen longer, but the hook's own monotonic deadline still removes
its file, which refreshes the list, and an answer is checked against the
expiry before it is written.

## DEV-170 — The bridge's own temporary files don't fill a permission folder (BR-3, SEC-7)

Each permission folder holds requests (or responses, invocations, or the
Codex notice) published by writing `.adb-<UUID>.tmp` and renaming it into
place. A writer stopped between those steps, for example a hook ended by its
agent, leaves the temporary file behind. Retention also renames a file it
removes to `.adb-retiring-…` first. The inventory counted every name in the
request folder toward the 128 it reads, and refused the whole list as
`tooLarge` above that. Nothing removed leftover temporary files from the
permission folders, so they accumulated, and once they filled the inventory
the feed stopped. The 0.2.0 review found this.

Now:

- **Counting.** Names that start with `.adb-` are the bridge's own temporary
  and retiring files, never requests, so they don't count toward the 128.
  Every other name still counts, as before. The listing stays bounded: it
  must reach the end of the folder within 1,024 entries, or the list is
  refused as `tooLarge`. The end is taken from the directory listing itself,
  not inferred from how many names came back, so an entry whose name isn't
  valid UTF-8 still counts toward the 1,024, and an answer never relies on a
  listing the limit cut short. A read error partway through the folder still
  looks like its end, as it did before; that is not addressed here.
- **Cleanup.** The spool prune, which runs on launch and hourly, also removes
  the bridge's own temporary files more than a day old from the four
  permission folders (`requests`, `responses`, `respond-invocations` and
  `codex-notices`). It applies the same checks as in the event folders: an
  `.adb-<UUID>.tmp` name, and a regular file owned by the user with one link.
  It removes nothing else there, not even files named like events; Respond's
  publications still age out through `RespondRetention`. Like that retention,
  a failed cleanup in these folders doesn't stop the reader.

Unchanged: if the inventory is still too large, the feed stops, and the App
turns off Respond and the Codex reminder and shows the Island as unavailable
without retrying. It fails closed, as before; a retry policy is deferred.

## DEV-171 — Report each Island change once; re-mask only changed cards (NFR-7)

The 0.2.0 review found repeated work for every hook event:

- The feed sent the App a report after every refresh. Consuming an event
  deletes its file, which signals the events folder again, so each hook event
  caused at least two refreshes, and each sent a report. On the main actor,
  each report updates the integration and reconfigures the Island panel,
  which projects the Monitor again, masking every card's text, and redraws.
- Every refresh read `installer-status.json` twice: before consuming events,
  and again afterwards to catch a registration change that raced them.
- The Monitor rebuilt the exclusion rules from the user's patterns on every
  projection, and again for each Connected turn-end and prompt check.

Now:

- **One report per change.** The feed reports only when the update differs
  from the last one it sent. `IslandConnections`, `BridgeInstallStatus` and
  `IslandBridgeUpdate` are `Equatable`; nothing is encoded differently.
  `IslandConnections` compares its histories and active sessions but not
  the time of its last `apply`. That time only bounds `nextExpiry`, which the
  feed reads from its own value. A change that comes with time alone, such as
  a permission notice going stale or a Codex connection idling out, changes
  the active sessions and is still reported.
- **One status read when nothing was consumed.** The second read still runs
  whenever the refresh took a snapshot or consumed events. With nothing
  consumed, nothing can be obsolete, and a later change to the status file
  signals the root folder, which the feed watches.
- **Exclusion rules built when they change.** `IslandMonitor.useConnections`
  rebuilds them only when the patterns or the home folder change, compared
  byte for byte. The rules match characters exactly, so another spelling of
  the same text, which Swift's `==` treats as equal, is a different rule.
  Invalid rules still permit no Connected session.
- **Cards kept while their inputs are unchanged.** The Monitor keeps each
  session's last card with the row, connection and indexed flag it came
  from, and reuses it when all three are equal and every text the card uses,
  its session ID included, has the same bytes: masking works on exact
  characters. `IslandCard`'s initializer is a pure function of these inputs,
  so a kept card is the card a new projection would make. A changed session
  gets a new card, masked as before.

Not changed: the Island panel still restarts its index observation when the
Connected sessions it observes change, which happens at a session start or
end. The review suggested keeping one observation. But the Connected
sessions are a parameter of the observation's query, and the Monitor takes a
fresh snapshot as the privacy decision for a changed connection, so keeping
one observation would mean reworking both. On the development Mac, a
restarted observation delivered its first snapshot in a median 0.86 ms
(maximum 3.3 ms, 12 runs) from a synthetic index of 2,000 sessions with 40
events each, 5 of them running and Connected. That cost doesn't justify
the rework.

## DEV-172 — Island App cleanup from the 0.2.0 review; tones off the main actor (NFR-I1–I6)

The 0.2.0 review listed small problems in the Island App and its helpers.
Changed:

- **No Grok row.** Settings › Island no longer shows a fixed "Grok Build —
  Observe only" row. 0.2.x does not support Grok Build
  ([release scope](RELEASE-SCOPE.md), DEV-008), so the row named an
  integration that doesn't exist. Its string is removed from the catalog.
- **One mapping each.** The feed and the App's integration both use
  `BridgeAgent.agentKind` in ADIsland instead of their own copies of the
  mapping. `BridgeInstallRoots.written(by:)` now takes the agents of one
  action and returns the folders it writes, each once, the dashboard folder
  first. Settings uses it to ask for folder grants (DEV-161) and to load the
  saved grants for the preview and for the confirmed action, which each built
  the list again. A new test records Codex and Copilot hook events, each with
  its own session ID, and checks that each joins its own agent's session.
  Before it, only Claude events went through the feed in tests, so a wrong
  Codex or Copilot mapping went unnoticed.
- **Enabled agents kept.** The App's integration stores the agents that have
  a registered installation and updates them with the registrations, instead
  of building a new set at each of its five uses.
- **Layout computed once.** The open Island computes the height below its
  ears once per layout and draws its ears through one helper.
- **Configured JSON coders.** `BridgeJSON` keeps one configured encoder and
  one decoder instead of building them for every call. Both are `Sendable`
  and keep no state between calls.
- **Volume saved when a drag ends.** The volume slider keeps a draft while it
  is dragged and saves the volume when the drag ends, so the Island isn't
  reconfigured for every step of the drag. A change without a drag, from the
  keyboard or VoiceOver, is saved at once.
- **Tones off the main actor.** The review said that each tone built a new
  `AVAudioEngine`. Measured on the development Mac with Bluetooth output
  (silent buffers, 10–22 runs per measurement), building and connecting an
  engine took a median 2–3 ms, starting the output a median 51–70 ms (one
  run 353 ms) and stopping it a median 74–97 ms. An imported sound's
  `AVAudioPlayer` took a median 30 ms to start. All of this ran on the main
  actor, and an approval's tone starts just before the Island opens. Tones
  now play on one private serial queue, in the order the Island asks for
  them; the main actor only checks the preferences and picks the notes. Each
  built-in tone still gets a new engine: reusing one would save the 2–3 ms
  but would then have to follow output-device changes itself, which a new
  engine does by construction. The output still stops 300 ms after a
  built-in tone and 2.1 s after an imported sound, so it is idle between
  tones.

Not changed. The product owner decided after these measurements:

- **The hook callback.** The review suggested that `adb-hook` check its
  registration first, clean the session journal less often, and skip
  `ttyname` when no terminal is needed. Measured in-process on a debug build:
  parsing the input and building the event took 9.6 µs, `ttyname` 0.6 µs,
  reading the installer status 69 µs, and recording the event 1,009 µs with
  the journal cleanup and 537 µs without. The recorder must check the
  registration just before it publishes (DEV-117), so an earlier check adds a
  second status read to every registered event and saves at most about 10 µs
  for an unregistered one. The callback must read its input first in any
  case: an agent writing to a callback that has already exited can get a
  broken pipe. The cleanup's 0.5 ms and `ttyname`'s 0.6 µs are far inside the
  50 ms budget for a non-blocking exit.
- **Fixture code in Release.** Release includes the write, question and plan
  fixture requests in ADBridgeKit and ADIsland. A package build condition
  can't remove them: SyntheticQA, which uses them, builds the packages like
  Release (`-O`, whole-module optimization, only `SWIFT_PACKAGE` defined), so
  the condition would remove them there too. Real Respond plan approvals also
  use `IslandPlanFixture.Mode`. A Release App never reads fixture requests:
  it selects the fixture reader only when `qualifyPermission` is true, which,
  like the QA question `qaQuestion`, needs `AGENTDASH_SYNTHETIC_ONLY` at
  compile time. The helpers have no command that writes them.
