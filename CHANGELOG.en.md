# Changelog

[简体中文](CHANGELOG.md) · [All releases](https://github.com/cchen7/local-agent-dashboard/releases)

To upgrade, replace the old app; your existing index is kept.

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
