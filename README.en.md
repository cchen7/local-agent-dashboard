# Agent Dashboard

[简体中文](README.md) · [Download](https://github.com/cchen7/local-agent-dashboard/releases/latest) · [Changelog](CHANGELOG.en.md)

All your local Claude Code, Codex (CLI and desktop app) and GitHub Copilot CLI sessions in one Mac app. Search in English or Chinese to find last week's error discussion, catch up on a project's recent work, and see how many tokens each agent used and roughly what they cost.

<img src="docs/screenshots/search-en.png" alt="Searching sessions and opening the matching message">

## Features

- **Search every session.** Full-text search in English and Chinese opens the matching message; step through hits with `⌘G`. Narrow results with filters like `agent:codex in:7d "migration"`, and save frequent queries as Smart Groups.
- **Follow each project.** Sessions, topics and recent progress, grouped by workspace.
- **Token usage and cost.** Usage and throughput per agent, from the last hour to all time. Totals include cache reads and writes, and costs are estimated from public API prices. The menu bar also offers search and today's usage.
- **Dynamic Island.** Running sessions and Done at the top of the screen; click a session to open it. Install hooks for Claude Code, Codex CLI and Copilot CLI from Settings for instant updates, a jump to the session's terminal and, for Claude Code and Copilot CLI, Needs you.
- **Stays on your Mac.** No network access and no AI models. Sessions are read, never modified. Only when you confirm a hook action in Settings, or run `adb-hooks`, does the app change those agents' hook configuration; uninstalling restores the original file if it hasn't changed since. Common secrets are masked on screen by default.

<p>
  <img src="docs/screenshots/usage-en.png" width="49%" alt="Token usage">
  <img src="docs/screenshots/projects-en.png" width="49%" alt="Projects">
</p>

## Install

Requires an Apple silicon Mac with macOS 27 or later. The interface is available in English and Simplified Chinese.

1. Download the DMG from [Releases](https://github.com/cchen7/local-agent-dashboard/releases/latest) and drag AgentDashboard to Applications. The app is notarized by Apple.
2. On first launch, choose the agents to index and click **Start Indexing**. If your sessions are stored elsewhere, add the folder in **Settings → Sources**.
3. Optional: install hooks for your CLI agents in **Settings → Island**. If you move the app later, click **Repair** there.

[MITNC-1.0](LICENSE) · [Third-party components retain their own licenses](App/Resources/THIRD-PARTY-NOTICES.txt) · [Developer guide](AGENTS.md)
