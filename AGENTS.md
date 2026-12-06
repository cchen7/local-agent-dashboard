# AGENTS.md — Agent Dashboard

Instructions for coding agents (Codex, Claude Code, Copilot CLI, Grok Build, …) working in this repository.

If present, read the owner's `AGENTS.local.md` for project-local operating instructions. Keep private authorizations and signing credentials out of the public repository.

## What we are building

A native macOS app (macOS 27, Apple silicon only) that reads the local session records of the user's coding agents — Claude Code, Codex (CLI and desktop app), GitHub Copilot CLI and Grok Build — and turns them into a **read-only** dashboard:

- unified full-text search across agents, projects and environments (Chinese and English);
- per-session and per-project views: directory, main topics, latest progress, full transcript;
- a live token-throughput chart with multiple periods, cache-inclusive totals, and cost estimated from vendor list prices;
- a menu bar panel.

The app is **fully local and never touches the network.**

## Read before you write code

1. `docs/SPEC.md` is the single source of truth. Always read §0 (how to use the spec) and §2 (hard constraints), then the sections for your task. For M6, read §19 and the [Dynamic Island development gates](docs/DEVELOPMENT_PLAN.md#m6-dynamic-island) before changing any hook or permission.
2. The design is in the project Figma file (request access from the maintainer; frame and node IDs are in SPEC §11). The spec wins when they disagree; SPEC §18 lists the adjustments.
3. `docs/FORMATS.md` records what agent files really look like on this machine. It overrides SPEC §5 where they differ.
4. `docs/DECISIONS.md` records decisions made during implementation. Read it so you don't re-decide.

## Hard rules (never break; details in SPEC §2)

- **No network, ever**, including both planned M6 helpers. No `network.client` / `network.server` entitlements. No `URLSession`, `Network` framework, sockets, `WKWebView`, update frameworks, analytics or crash reporters. This includes localhost.
- **Agent sources stay read-only.** The App, event bridge, tests and ordinary tools never change agent files; read external SQLite only from a snapshot copy. The sole M6 exception is the hooks installer (ADHooksKit) for its listed personal hook entries, backups, receipts, stable links and status (SPEC §19.2). It runs as the user-run `adb-hooks`, or in-process in the App only after the user clicks Install, Update, Repair or Uninstall in Settings › Island, reviews the preview and confirms (the one earlier write creates the empty `~/.agent-dashboard` the user names in a save panel); write access comes only from folders the user grants in a system panel. Never automatically, in the background, or as a child process. Use disposable configs for automated tests.
- **No AI.** No model calls of any kind, including Apple's on-device Foundation Models, NaturalLanguage embeddings, Core ML. Topics, titles and status come from deterministic rules (SPEC §10).
- **Entitlements are frozen per shipping artifact** (SPEC §12.1). M6 additions are gated by EXP-I4 and confined to the private spool and opt-in precise Jump. Keep dependency rules unchanged: GRDB.swift (pinned); zstd only if `.jsonl.zst` files really exist.
- **No child processes** in the product, including island helpers. The only M6 Apple Events exception is opt-in precise Jump from the App to Terminal, iTerm2 or Ghostty after consent; otherwise activate the app only. When macOS declines that activation or does not confirm it within 0.5 s, Jump may open the same running app through NSWorkspace, which behaves like clicking its Dock icon (owner-approved, DEV-162).
- **No automatic approval.** Do not install a blocking hook unless EXP-I2 proved the exact client/version returns to its own prompt with no tool execution on failure. Grok v1 is reminders only.
- **Session content stays private:** never put it in logs (`os.Logger` with `privacy: .private`), commits, PR descriptions, issues, fixtures or screenshots shared outside this machine.

Changing any of these needs explicit approval from the product owner. Do not implement it; raise it as a question in the PR.

## Hard rules for input development and QA

- **Fix one built-in macOS input source per real keyboard run.** Use Apple Pinyin – Simplified to type and commit Chinese, and ABC for ASCII and shortcuts. Select and verify it before sending keys, then keep it fixed for the entire run. Never test with a third-party input method.
- **Only a dedicated desktop QA runner may select the required source.** For an authorized keyboard run in the signed, isolated SyntheticQA app on an unlocked desktop, the runner may look up that specific, already enabled Apple source and select it. Record the original source first. Before sending keys, verify current source, target focus and existing input access. Stop if any check fails. On success or failure, restore and verify the original source if the runner's selected source is still active; leave a newer user selection alone and report a failed restoration. Do not list all sources, cycle layouts, enable or disable sources, or request input permissions.
- **Keep source selection outside the App and Xcode test targets.** Product code, ordinary tests and general desktop tools must not enumerate or change input sources or request input permissions. The existing fixed-input test driver may verify the current source and post guarded keys only to the synthetic App. Use native text controls.
- **Actual Chinese typing is required for search acceptance.** Unattended UI tests can prefill a synthetic query and verify search, results, paging and navigation. Separately verify Apple Pinyin composition and commit in the real search field. If the source, target focus or existing automation access cannot be verified, send no keys and record that case as unverified. Follow the [input QA matrix](docs/reports/FIXED-INPUT-QA.md) for new or changed search, text entry and shortcuts.

## Workflow

1. Take the next task from the current milestone (SPEC §16). Keep changes small and focused.
2. **Before writing or changing an adapter:** capture sanitized fixtures from real files with `Tools/fixture-capture` (SPEC §15.2), compare them with SPEC §5, and record differences in `docs/FORMATS.md`.
3. **Before M1:** complete exploration task **EXP-1** (SPEC §5.1.1) on representative Codex environments. Report field values and counts only.
4. Write or extend tests first for parsers and accounting. Golden token tests must match hand-computed totals **exactly**.
5. Implement within the module boundaries in SPEC §4.2. Dependencies point downward only; the app target never runs SQL directly.
6. Run the checks below. Fix everything before you commit.
7. Update `docs/FORMATS.md`, `docs/DECISIONS.md` and, when behavior changes, `docs/SPEC.md`.
8. Commit with requirement IDs, e.g. `feat(ADP-CX): count tokens from last_token_usage`.

## Commands

These are created in milestone M0. Keep this section accurate if names or paths change.

```bash
# Build the app
xcodebuild -project AgentDashboard.xcodeproj -scheme AgentDashboard \
  -destination 'platform=macOS,arch=arm64' build

# Package unit tests (adapters, store, search, insights, pricing)
swift test --package-path Packages/AgentDashKit

# App tests (UI smoke, performance)
xcodebuild test -project AgentDashboard.xcodeproj -scheme AgentDashboard \
  -configuration SyntheticQA -destination 'platform=macOS,arch=arm64'

# Guardrails — must pass before every commit
Tools/check-entitlements.sh path/to/AgentDashboard.app
Tools/forbid-apis.sh
Tools/check-dependencies.sh

# Developer-tool tests (synthetic inputs only)
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s Tools/tests -v

# Price table
Tools/pricing/validate pricing/pricing.json
Tools/pricing/models-seen --index-snapshot /path/to/approved-index-copy.sqlite
Tools/pricing/install --apply
```

For local ad-hoc App validation, follow the build/re-sign/test-without-building
procedure in `docs/reports/M0-FOUNDATION.md`. Use the isolated SyntheticQA build
and run `Tools/check-synthetic-launch.sh` against the signed artifact before
UI validation. It must refuse a launch missing `--synthetic`. If the UI host
cannot expose a menu entry, a skipped test is not acceptance: obtain the real
panel/reopen assertions in the documented manual-entry mode. Inspect only
the verified test app's windows and avoid tools that can auto-launch it.

## Code map

| Path | What lives there |
|---|---|
| `App/` | SwiftUI app: windows, menu bar panel, settings, onboarding, views, entitlements, resources |
| `Packages/AgentDashKit/Sources/ADCore` | Domain models and utilities |
| `…/ADAdapters` | One adapter per agent (`AgentAdapter` protocol) |
| `…/ADStore` | GRDB database, migrations, FTS5, rollups, archive |
| `…/ADIngest` | Sources, FSEvents, incremental tailing, checkpoints |
| `…/ADSearch` | Query syntax, ranking, snippets, CJK tokenizer |
| `…/ADInsights` | Titles, keywords, latest progress, status inference |
| `…/ADPrivacy` | Secret masking, exclusions |
| `…/ADPricing` | Price table loading, matching, cost calculation |
| `…/ADBridgeKit` | M6 hook file protocol, spool, masking (used by `adb-hook`, `adb-hooks` and the App) |
| `…/ADHooksKit` | M6 hooks installer: plan, preview, apply, receipts, backups (used by `adb-hooks` and the App's confirmed Settings action) |
| `Packages/AgentDashKit/Tests/Fixtures/` | Sanitized or synthetic fixtures only |
| `pricing/` | `pricing.json`, schema, `UPDATE_PLAYBOOK.md` |
| `Tools/` | fixture-capture, synthgen, pricing tools, guardrail scripts |
| `docs/` | `SPEC.md`, `FORMATS.md`, `DECISIONS.md` |

## Conventions

- Swift 6 language mode, strict concurrency `complete`. Deployment target macOS 27, arm64 only — no `#available` branches.
- SwiftUI first; AppKit only where SwiftUI cannot do it. Swift Charts for charts.
- Parsers are tolerant: unknown records are kept and counted, never crash (SPEC ADP-1…ADP-7). No force unwraps or `try!` in parsers.
- Every write is an idempotent upsert keyed by a deterministic dedupe key.
- Times are stored as UTC milliseconds and shown in the user's local time zone.
- User-facing strings go through `Localizable.xcstrings` (English and Simplified Chinese).
- Use semantic system colors and SF Symbols; agent colors are fixed in SPEC §11.9.

## Token and cost accounting traps (read SPEC §5 and §8 before touching them)

- Claude Code repeats the same `usage` on every line of one response — dedupe by `message.id`. Resumed sessions copy history — dedupe events by `uuid`.
- Codex: use `last_token_usage` only; never sum `total_token_usage`; `input_tokens` includes cached input; index `event_msg` text, not `response_item` copies.
- Copilot CLI: prefer per-call `session.usage_record`; `session.shutdown` metrics are cumulative — diff them; `inputTokens` includes cache reads and writes; subagent records are already in the parent total.
- Grok Build: `updates.jsonl` is the authoritative log; `signals.json` is cumulative — diff it; rewinds and forks need dedupe.
- Totals always include cache reads and writes. Cost is a list-price estimate stored in micro-USD.

## Definition of done

- Builds without new warnings; all tests pass; guardrail scripts pass.
- New or changed parsing has sanitized fixtures and golden tests.
- UI work is compared against Figma at minimum (960×600), default (1120×720) and large (1440×900) window sizes, in dark mode first, then light mode.
- Performance-sensitive work meets the budgets in SPEC §13.
- Docs updated (`FORMATS.md`, `DECISIONS.md`, `SPEC.md` when behavior changed).
- The PR description lists requirement IDs and any decisions taken.
- For each M6 PR, an independent subagent that did not implement the change reviews the final head SHA before merge. Record its verdict, address blocking findings, and re-review any new head.

## When unsure

- Choose the most conservative option (fewer permissions, fewer dependencies, read-only), write it down in `docs/DECISIONS.md`, and keep going.
- Stop and ask the product owner only for: a new entitlement, a new dependency, anything involving network or AI, or a change to a confirmed decision (SPEC §17, D-1 to D-6).

## Recurring task: updating prices

When asked to update prices, follow `pricing/UPDATE_PLAYBOOK.md` (summary in SPEC §8.5): run `models-seen`, take prices only from official vendor pricing pages, **append** new effective-dated entries (never edit old ones), run `validate`, run `install`, and open a PR listing the changes and their sources. This task may use the network on the developer machine to read vendor pages; the app itself never does.

## Tool-specific notes

- Claude Code reads `CLAUDE.md`; it contains the single line `@AGENTS.md`, so these rules apply there too.
