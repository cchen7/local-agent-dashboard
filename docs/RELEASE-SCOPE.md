# Agent Dashboard 0.2.x release scope

Agent Dashboard 0.2.x is a local app for Apple silicon Macs running
macOS 27. It indexes the following local records read-only:

| Source | Supported input |
| --- | --- |
| Claude Code | Local project session records and supported subagent records. |
| Codex | Local rollouts from Codex CLI and the desktop app, including supported compressed rollouts. |
| GitHub Copilot CLI | Local session event streams. A workspace that has only metadata is not an indexed transcript or usage source. |
| Grok Build | Not supported in 0.2.x. The format capture and adapter are deferred under DEV-008. |

Search covers English and Chinese text in the indexed records. The app
shows session and project history, token usage, and estimated cost. A
cost is an estimate from public API list prices; usage without a known
model and effective rate remains unpriced.

Cloud sessions and transcript export are outside this release. The app
does not change an agent's session records or make network requests.

0.2.x adds the Dynamic Island ([SPEC §19](SPEC.md#19-dynamic-island-fr-001-v03-m6),
scope in [DEV-163](DECISIONS.md)). It shows indexed sessions with no hooks.
Optional lifecycle hooks for Claude Code CLI, Copilot CLI and Codex CLI are
installed, updated or removed only after the user reviews and confirms the
change in Settings or runs `adb-hooks` (DEV-161); they write events only to a
private local folder. Responding in the Island is off by default and limited
to explicitly launched Claude Code CLI 2.1.337 Write, question and plan
requests. Verified Homebrew Codex CLI builds get a read-only reminder; Codex
decisions stay in its terminal.

The broader product spec still includes Grok Build as a planned source.
For 0.2.x, the data acceptance checklist applies to the three supported
sources above; the counting tolerance and per-agent pricing checks
still apply. The [release checklist](SPEC.md#155-release-checklist)
and [distribution checks](RELEASE-VERIFY.md) determine release readiness.
