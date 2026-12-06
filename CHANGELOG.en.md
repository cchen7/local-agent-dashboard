# Changelog

[简体中文](CHANGELOG.md) · [All releases](https://github.com/cchen7/local-agent-dashboard/releases)

To upgrade, replace the old app; your existing index is kept.

## 0.2.0 — 2026-12-06

The first release with the Dynamic Island. After upgrading from 0.1.x the Island is on; turn it off in **Settings → Island**.

- **Dynamic Island.** The top of the screen shows running Claude Code, Codex and Copilot CLI sessions: Working, Needs you, Done and Failed. On a notched display it sits beside the notch; on other displays it is a pill at the top center. Hover or press `⌃⌥Space` to open the session list, and click to jump to the session's terminal or app. Choose which displays show it, what the right side shows, compact ears, sounds (including local sound packs) and whether it hides in full screen. By default it is left out of screen recordings and screen sharing.
- **Connect your CLI agents (optional).** In **Settings → Island**, install hooks for Claude Code, Codex CLI and Copilot CLI. You review the exact changes before anything is written, and you can update, repair or uninstall them later, which restores the original file. Once connected, the Island updates instantly: Needs you when the CLI asks for permission, and Done as soon as a turn ends. The hooks write events only to a private folder on your Mac.
- **Respond to Claude from the Island (optional, off by default).** For Claude Code CLI 2.1.337, launch Claude with a command copied from Settings to approve, deny (with an optional reason) or answer a single Write, question or plan request in the Island. If you don't respond in time, the terminal's own prompt takes over. Buttons wait a moment after they appear, so a double-click cannot decide a request you haven't seen.
- **Codex approval reminders.** Verified Homebrew Codex CLI builds (0.173.0 and 0.174.0) can remind you in the Island to handle approvals in the terminal. Other builds start normally without the reminder.
- **More reliable Jump.** If macOS doesn't switch to the terminal, Jump opens that app as if you clicked its Dock icon.
- Known limits: notch alignment on 14″ and 16″ MacBook Pro models and ProMotion refresh rates were not tested on real hardware; VS Code-family editors are brought forward but no project folder is opened; system notifications come in a later release.

## 0.1.3 — 2026-11-30

- **Less background work during long live sessions.** Topics are refreshed about 30 seconds after new messages arrive instead of after every write. A session's previous topics stay visible until then.
- **Project session rows show usage.** In Projects → Sessions, each session shows its tokens and estimated cost, the same values as on the Sessions page. The project totals still follow the selected period.
- **Unpriced model names follow your masking setting.** Settings → Pricing → Unpriced models now honors Privacy → "Mask displayed credentials". Copy Unpriced Models still masks what it copies.
- Release builds no longer contain code that only the app's automated tests use.

## 0.1.2 — 2026-11-27

- **Indexing resumes automatically at launch.** Sources that were being indexed when you last quit continue from where they stopped. A source you stopped with "Stop Indexing" stays stopped. After upgrading from 0.1.0 or 0.1.1, click "Start Indexing" once more in Settings → Sources for each source you want indexed; after that the app remembers it.
- **Far fewer disk writes during live indexing.** Topic term frequencies now only write the parts that changed. With one long session updating continuously, writes dropped from about 720 MB per 3 minutes to about 23 MB per 10 minutes.
- **Fixed** the tab icons at the top of the Settings window jittering while indexing.

## 0.1.1 — 2026-11-24

- Faster search sorted by token usage: in a benchmark with 1 million usage records, P95 dropped from about 140 ms to about 50 ms.
- Faster index clearing and bulk session exclusion: deleting 20,000 sessions went from about 5 s to 0.04 s.
- With display masking turned off in Privacy, project names and group labels on the Token Usage page also show in full; before, that page always masked them.
- Release builds no longer contain test preview data.
- Claude Code usage was reconciled against the CLI's own statistics. Response counts and output match; the CLI's input and cache figures are about 10–13% higher, likely from requests the CLI does not write to its session records. See [FORMATS.md](docs/FORMATS.md#scope-of-native-accounting-verification).

## 0.1.0 — 2026-11-24

First public release: a local, read-only macOS dashboard for your coding-agent sessions, supporting Claude Code, Codex (CLI and desktop app) and GitHub Copilot CLI. It needs no network connection and calls no models.

- Search sessions in Chinese and English in one window, and jump from a result to the original message.
- Browse projects, sessions and recent progress by working directory. See token usage, including cache reads and writes, and cost estimated from public API prices, in the main window or the menu bar.
- Add local sources in Settings, and configure index redaction and folder exclusions.
- Known scope: Grok Build, cloud sessions and session export are not included. Anonymous Copilot calls that cannot be shown to overlap a cumulative snapshot are counted separately, so totals may be high.
