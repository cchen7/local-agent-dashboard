# Development plan

## Roles and current scope

The coordinator owns task sequencing, shared decisions, code review, and PR merges.
Coding agents own one assigned worktree and return a scoped change with verification
evidence. The product owner resolves changes to confirmed product decisions.

The following sections record the historical implementation plan. The coordinator
also owned EXP-1. Consult the release tags for shipped behavior.

The first commit establishes the previously uncommitted specification, repository
instructions, and this handover. It is the prerequisite for linked worktrees, not
an M0 acceptance result. All subsequent implementation changes go through PR review.

## First development wave

| Task | Branch | Worktree relative to the main checkout | Ownership | Prerequisites |
|---|---|---|---|---|
| [M0 foundation](tasks/M0-FOUNDATION.md) | `feat/m0-foundation` | `.worktrees/m0-foundation` | Xcode project, App skeleton, Swift package, domain contracts, store migration and tests | Can start; app verification waits for Xcode |
| [M0 tooling](tasks/M0-TOOLING.md) | `feat/m0-tooling` | `.worktrees/m0-tooling` | Guardrails, fixture-capture tool and synthetic tests | Can start independently |
| EXP-1 | Coordinator | Main checkout | Metadata-only Codex environment exploration; `FORMATS.md` | Required before M1 |

Both coding branches start at the same reviewed documentation baseline. Only the
foundation agent edits `Package.swift`, package source/test targets, the Xcode
project, App files and localization. Only the tooling agent edits `Tools/`.
Neither changes product decisions, another worktree, global configuration, agent
source directories, or the other agent's branch.

Agents place proposed decisions and results in their own `docs/reports/<TASK>.md`.
The coordinator incorporates accepted decisions into `DECISIONS.md` and changes
to behavior into `SPEC.md`. This avoids concurrent edits to shared documents.
The coordinator owns `FORMATS.md` until the EXP-1 handover is complete.

## Dependency order

1. Bootstrap → M0 foundation and M0 tooling in parallel; coordinator completes EXP-1.
2. Merge reviewed tooling. Foundation brings current `origin/main` into its own
   branch and runs the combined guardrails, package tests, and app checks.
3. Close M0 only after the signed application's source-directory reads or bookmark
   fallback have been exercised on this Mac. Compilation alone does not prove this.
4. M1: capture and review sanitized Claude/Codex fixtures first; freeze the minimal
   adapter/store/checkpoint contracts; then allocate separate Claude, Codex and
   ingest tasks. Session list/detail integration follows working ingestion.
5. M2: repeat capture-before-parser for Copilot and Grok; add Sources/settings,
   path mappings, onboarding and health reporting.
6. M3: search/query syntax, deterministic insights, Projects and status inference.
7. M4: pricing engine/table/tools, token aggregation, charts and menu bar; fill real
   prices only from official vendor pages. Do not use the SPEC's zero-price example.
8. M5: retention/archive, masking and exclusions, responsiveness, performance and release.

Do not pre-create every future branch from today's empty skeleton. Create each
wave from the accepted `main` after its contracts and prerequisites are available.

## Review and merge gate

- PRs target `main`, identify requirement IDs, and explain behavior and evidence.
  The coordinator is the merger; coding agents do not merge their own PRs.
- Review the full diff and relevant callers, boundaries and tests. Parser and
  accounting changes need sanitized fixtures and exact hand-computed golden totals.
- Re-run relevant checks at the actual PR head. When the base changes, verify the
  integrated result before merging. A historical green run is not sufficient.
- All applicable existing checks must pass. A skipped check is recorded with its
  cause; it is never called passed. Missing Xcode keeps app acceptance pending.
- UI evidence uses synthetic data, the three SPEC window sizes, dark then light
  mode, and Figma node comparisons. No real session screenshots in a public PR.
- No raw source logs, credentials, local environment dumps, or real conversation
  text in commits, PRs, fixtures or reports. Aggregate field values/counts are okay.
- Prefer squash merge for a scoped task PR after approval. Keep worktrees and
  branches while there is uncommitted work; do not force-push or delete them as cleanup.

For any new or changed search field, editable form, shortcut or UI test, map the
change to the [fixed input QA matrix](reports/FIXED-INPUT-QA.md) during review.
Include the Dashboard and menu bar search fields, saved searches, source rules,
thresholds, privacy rules, and any new settings input. Report actual Apple Pinyin
and ABC results separately from prefilled functional tests; an unverified input
case remains open for release.

## M6 Dynamic Island

FR-001 v0.3 is accepted for **after M5**. [SPEC §19](SPEC.md#19-dynamic-island-fr-001-v03-m6)
is the implementation contract. Keep the 0.1.x baseline until each gated change
ships; planning an exception does not change a signed binary or prove a client
supports it. Each independently acceptable work item gets its own branch and PR.

| In order | Deliverable | Evidence before moving on |
|---|---|---|
| I0 · Explore | Record observed versions, client surfaces, sanitized fixtures and outcomes in [FORMATS.md](FORMATS.md); update the agent/terminal capability tables from evidence. | EXP-I1–I7 below each have a result or explicit unavailable/deferred disposition. Missing evidence disables the matching feature; it must not delay no-hooks Observe. EXP-I8 is optional. |
| I1 · Observe | Non-activating panel, notch/external layouts, Monitor and Done/Failed, sounds and usage readout from the existing index. | With **no hooks**, type in a terminal while two representative sessions update. Hover to expand, then ⌘-click the correct indexed session. Check focus, 1024×640 and a no-notch display, and measure NFR-I4. |
| I2 · Connected | Signed helpers, private spool, precise events, terminal hints, app-level Jump and Island settings. | Measure NFR-I1/I3. Verify BR-1 on the bridge inside the distribution App (valid signature, matching Team ID, Hardened Runtime). Install twice and uninstall on disposable configs; preserve unrelated entries and restore original bytes without intervening edits. Verify no config writes by the App. |
| I3 · Respond | Per-agent opt-in permission, and verified question/plan flows for Claude. | EXP-I1/I2 on the exact version and surface, NFR-I2 and all §19.3 failure cases. Observe both the native prompt and absence of tool execution until the user answers. No evidence → no blocking hook. |
| I4 · Polish | Precise Jump and ambiguity chooser, capture exclusion, local sounds/optional packs, localization and fit. | Demonstrate correct target with 10+ tabs, Ghostty ambiguity and denied-consent fallback. Verify an actual screen recording, native focus and the entire ISL-87 display matrix. Separate manual hardware gaps from passing simulated cases. For 0.2.0, hardware the test Mac lacks is recorded as a gap (DEV-163). |

The [current built-in cadence report](reports/M6-CURRENT-BUILTIN-CADENCE.md)
measures NFR-I5 in both ear layouts on the tested 60 Hz notched display.
It does not replace the remaining ISL-87 display matrix.

The [constrained viewport report](reports/M6-ISLAND-VIEWPORT-FIT.md) checks
Monitor, Write, Plan and Question in two signed test viewports. It records
the display and Dock geometry tests separately from native window evidence.

The [0.2.0 native evidence report](reports/M6-NATIVE-0.2.0.md) records the
display matrix in real display modes of the test Mac (including lid closed),
capture exclusion, decision arming, real-service Respond and an in-App
reinstall, and names the hardware gaps left by DEV-163.

The [current Connected idle report](reports/M6-CURRENT-CONNECTED-IDLE.md)
measures NFR-I4 on one signed build with the Island disabled, in Observe,
and Connected to an empty disposable spool. It separates early idle after
the native grant from a later settled window.

The [packaged event-to-visible report](reports/M6-PACKAGED-VISIBLE-LATENCY.md)
measures NFR-I1 from the ordinary packaged lifecycle helper to a visible
Monitor card at 29→30 running sessions. It separately records observed
prompt-helper exits and keeps earlier NFR-I3 outliers in scope.

The [packaged response latency report](reports/M6-PACKAGED-RESPOND-LATENCY.md)
measures NFR-I2 for explicit Write, question and manual plan approval on the
pinned CLI using the App's packaged helpers. The earlier
[signed fixture report](reports/M6-RESPOND-LATENCY.md) used a separate test helper.
The [packaged queue report](reports/M6-PACKAGED-QUEUE.md) covers the representative
30-session, 10-request workload separately. These runs do not qualify the
real-provider or distribution gates.
The [packaged capability record](FORMATS.md#qualified-packaged-claude-decisions)
identifies what subsequent signed runs proved for Write, questions and plans.
Separate provider, installation and distribution evidence is still required.

**I0 experiments.** Use invented sessions in an isolated test profile; publish
only synthetic or sanitized fixtures. A public description, a replay or a process
exit code alone cannot establish what the real agent did on timeout.

| ID | Question to settle on the tested build |
|---|---|
| EXP-I1 | What event, session ID, input and decision actually reach each CLI? Capture permission and Claude question/plan round trips; verify Copilot session-ID mapping and Grok duplicate suppression. |
| EXP-I2 | For each candidate blocking client/version, test empty output, explicit release and hook timeout with a harmless observable action. Record whether the native prompt appeared **and** whether the action ran before the user answered. Unsafe or unknown → reminders only. |
| EXP-I3 | Which other agents expose a question or plan event **and** a supported answer path? Without both, show only a reminder within the supported tier. |
| EXP-I4 | Can a signed sandboxed test build use only the spool grant and the three consented Automation targets? Test rejection as well as success. Use a user-selected spool bookmark or app-level Jump if the respective permission is unavailable. |
| EXP-I5 | Test personal hooks independently in Codex desktop and Copilot app; CLI success does not cover either. No callbacks → Observe only. Record which clients consume a shared registration. Without a tested client filter, one unverified consumer bars a shared blocking entry. |
| EXP-I6 | Verify Terminal/iTerm2 TTY selection, Ghostty cwd/title ambiguity, chooser and script-disabled fallback. Record other terminals' capabilities without adding a target to D-I4. |
| EXP-I7 | Is a Claude rate-limit reading already on disk? Record the observed schema or absence without content; never call a usage API. |
| EXP-I8 (optional) | Can the sandbox detect crowded menu-bar bounds without a screen-recording grant? Otherwise retain manual Standard/Compact ears. |

**Merge gate for every M6 PR.** Hand the base/head SHAs, requirement IDs, scope,
candidate evidence and remaining gaps to a subagent that made no part of the
change. It reviews that exact diff read-only. For Respond, the reviewer must
independently check that no user decision means no tool execution. Record the
verdict and any blocking findings on the PR. After fixes, re-run the applicable
checks and obtain an independent verdict on the **new** head. The coordinator
merges only an accepted, reviewed SHA; if the base changes, verify the combined
result as required by the general review gate above.

## Remaining development and acceptance review

Use the exact integrated candidate for release checks. A feature passing on a
previous branch is useful evidence but does not close the combined release gate.

| Goal | Remaining acceptance and development work |
|---|---|
| G1 · discovery and ingest | Verify installed-source access, onboarding, permission recovery, re-scan, watcher latency and exact counts on the combined app. Grok capture and adapter support stay deferred until a real source is available (DEV-008). Source settings and path/environment rules follow the form tests in the input matrix. |
| G2–G4 · search, sessions and projects | Verify the combined flow through search, filters, saved groups, grouping, transcript/tool navigation, archived search, Overview and Projects. Keep real Pinyin input and ABC shortcuts as separate acceptance cases. |
| G5–G7 · usage, menu bar and cost | Verify period, metric and filters, exact cost spot checks, pricing fallback and re-quote, and native menu panel search and actions. Include General’s clock and optional menu readout in release checks. Treat any local approval notification according to §11.5; apply the input matrix to new fields and shortcuts. |
| M5 · release | Verify archive and rebuild integrity, exclusion and retention behavior, both appearances and both UI languages, all §13 budgets, and the §15.5 checklist on the combined candidate. Track Developer ID signing and notarization separately from the local ad-hoc test build. |

Include search-filter token edits next to a Chinese composition in the
Apple Pinyin release checks, plus removal and focus shortcuts under ABC.
Grok fork display still needs real format evidence.

## Known gates and questions

| Item | Current disposition |
|---|---|
| Xcode | Xcode 27.2 is installed. Use command-local `DEVELOPER_DIR`; actual M0 build and signed/UI evidence is in the report. No global developer-directory change is needed. |
| GRDB version | The dependency is approved but no exact version is specified. Foundation selects a compatible release using official/versioned docs and commits an exact pin plus `Package.resolved`. |
| FTS registration | M0's schema requires `agentdash` to be registered before migration. GRDB-specific registration belongs in ADStore; reusable pure token splitting can live in ADCore. Do not create ADStore → ADSearch or use `unicode61` while claiming CJK acceptance. |
| Codex environments | See `FORMATS.md`. A model ID does not identify the execution environment; independently verify provider and model when launching a worker. |
| Status precedence | Owner-approved correction is in SPEC §10.4 and decision DEV-002. |
| Retention/rebuild | Before M5, resolve how rebuilding `token_minute` preserves rollups for already-expired `token_events` (§6.4 vs §6.5). Do not silently lose retained history. |
| Historical price changes | Before M4, clarify backdated effective prices vs the statement that historical costs never change. Show recomputation impact; do not rewrite old price entries. |

The latter two questions do not block M0. Ask the owner before implementing behavior
that changes their confirmed retention or pricing expectations.
