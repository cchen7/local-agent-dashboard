# Changelog

[简体中文](CHANGELOG.md) · [All releases](https://github.com/cchen7/local-agent-dashboard/releases)

To upgrade, replace the old app; your existing index is kept.

## 0.2.1 — 2026-12-19

Fixes and less background work; supported features are unchanged.

- **Much faster live indexing for Codex.** Each prompt sent in Codex used to make the app reread every known Codex session file (about 900 on the development Mac). Now only files that changed are read. Claude Code sessions also take fewer database writes.
- **Island reviews and reminders no longer stall.** Temporary files left behind when a hook stopped midway used to pile up until the Island turned off reviews and reminders and showed as unavailable. They no longer count as requests, and ones older than a day are cleaned up at launch and every hour.
- **A quieter Island when idle.** With Respond or reminders on, the app no longer reads the request folder every 40 ms; it reads it only when the folder changes or a request expires. Each hook event refreshes the Island once, only changed session cards are masked again, and tones no longer run on the main thread.
- **Smoother session lists and transcripts.** Sessions are no longer looked up and transcripts reparsed every time the window changes focus or a live update arrives.
- **Fixed a rare crash.** When two session IDs differed only in Unicode spelling (for example, two encodings of "é" in a project path), search results and the project-grouped list could crash. Both sessions now show and open separately.
- Settings → Island no longer shows a Grok row; 0.2.x does not support Grok Build.

## 0.2.0 — 2026-12-06

The first release with the Dynamic Island. After upgrading from 0.1.x the Island is on; turn it off in **Settings → Island**.

- **Dynamic Island.** The top of the screen shows running Claude Code, Codex and Copilot CLI sessions: Running, Done and Failed. On a notched display it sits beside the notch; on other displays it is a pill at the top center. Hover or press `⌃⌥Space` to open the session list, and click a session to open it in the Dashboard. Choose which displays show it, what the right side shows, compact ears, sounds (including local sound packs) and whether the collapsed Island hides in full screen. By default it asks macOS to leave it out of window sharing; some recordings and screen shares may still show it, so turn the Island off when it must stay hidden.
- **Connect your CLI agents (optional).** In **Settings → Island**, install hooks for Claude Code, Codex CLI and Copilot CLI. Before each install, update, repair or uninstall you review the hook entries it adds or removes, and nothing is written to the agent's file until you confirm. Uninstall removes those entries and, if the file hasn't changed since, restores it exactly. Codex asks you to trust the new hooks the next time it starts. Once connected, the Island updates instantly: Needs you when Claude Code or Copilot CLI asks for permission, Done as soon as a turn ends, and clicking a session jumps to its terminal. The hooks write events only to a private folder on your Mac.
- **Respond to Claude from the Island (optional, off by default).** Turn on **Review Claude requests** and launch Claude Code CLI 2.1.337 with the Write, question or plan command copied from Settings. You can then approve, deny (with an optional reason) or answer that kind of request from that session in the Island. If you don't respond in time, the terminal's own prompt takes over. Reviews need connected hooks and turn off when you disconnect or quit. Buttons wait a moment after they appear, so a double-click cannot decide a request you haven't seen.
- **Codex approval reminders.** Turn on **Show Codex terminal reminders** and launch Codex with the command copied from Settings. Each command starts one session. Verified Homebrew Codex CLI builds (0.173.0 and 0.174.0) then remind you in the Island when a shell command needs approval in the terminal; other Homebrew builds start normally without the reminder. Reminders need connected hooks, turn off when you disconnect or quit, and can't be on at the same time as Claude reviews.
- **More reliable Jump.** If macOS doesn't switch to the terminal, Jump opens that app as if you clicked its Dock icon.
- Known limits: hooks were verified on Claude Code 2.1.337, Copilot CLI 1.0.89 and Codex CLI 0.174.0; other versions are untested. Notch alignment on 14″ and 16″ MacBook Pro models and ProMotion refresh rates were not tested on real hardware. VS Code-family editors are brought forward but no project folder is opened. System notifications come in a later release.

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
