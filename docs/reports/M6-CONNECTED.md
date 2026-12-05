# M6 I2 — non-blocking local events

Only the six non-blocking callbacks observed in I0 are offered. No permission,
question, plan, deny/allow or timeout decision is registered. Claude callbacks
inherited by Grok are ignored. The installer does not ask for agent credentials
or launch an agent; unsupported clients stay in Observe. Registration of
personal callbacks is not evidence that a desktop app consumes them.

## What the user runs

The commands below refer to the installed App's actual location. Settings
copies a command; the App must never execute it.

```sh
"/Applications/AgentDashboard.app/Contents/Helpers/adb-hooks" install --agent claude --dry-run
"/Applications/AgentDashboard.app/Contents/Helpers/adb-hooks" install --agent claude
"/Applications/AgentDashboard.app/Contents/Helpers/adb-hooks" status --json
"/Applications/AgentDashboard.app/Contents/Helpers/adb-hooks" uninstall --agent claude
```

Copilot uses `--agent copilot`; `--all` includes only existing supported
personal profiles. Inspect the proposed entries, then explicitly confirm.
Existing JSON formatting outside insertions is retained. Ambiguous JSON, links,
world/group-writable inputs and unowned matching callbacks are refused. Backups
beside the original files are private and are deliberately kept after uninstall.
When nobody has edited the config since install, uninstall restores the original
bytes (or removes an originally absent file). After other edits, it removes
only its own callbacks. Stable links are removed after the last managed agent
is uninstalled. The installer alone owns the small receipt under its private
`installer/` directory. The App and notification bridge contain no config
editor. Do not use an ancestor-symlinked path for the spool.

Status checks the actual executable pair and both stable links. A confirmed
reinstall repairs missing links; a displaced owned symlink is backed up before
repair. A conflicting regular file is never replaced. On uninstall, a Copilot
entry shared with a user-added PowerShell action retains that action; a
customized handler that cannot be separated safely requires manual reconciliation.

## App integration

`IslandSpool(directory:)` takes exactly the authorized product spool. Open
`changes()`, then process the initial yield; drain `consumeEvents(limit:)`
until `hasMore` is false. Each file has one consumer and is removed after
reading. Store the rejection and unknown-version counts. `sessionSnapshot()`
recovers the latest persisted activity and lifecycle boundary after App
relaunch; an ended session must not become a live card. The watcher also
observes the installer's `installer-status.json`. If the selected spool is
renamed/deleted, the stream ends; revalidate the selected location before
rebinding. Run `prune()` at startup and hourly. The app uses a private
heartbeat to identify its reader. The non-blocking helper does not wait for
the app, consult a response file or issue a decision.

The folder chooser opens the expected island folder for explicit confirmation.
Confirming a parent or any other folder is rejected; after selection and
relaunch, verify the scoped URL and the pinned directory identity.

Each session has a private checkpoint directory. Concurrent helpers publish
separate immutable checkpoints and remove superseded ones only after newer
records exist. An end or a newer start without a hint clears the old terminal
and directory, even if it is delivered after a prompt. The App uses the start's
own 24-hour validity and ignores hints copied into queued prompts by older
helpers. An invalid event that cannot be removed is counted and
skipped on subsequent batches until that filesystem object changes.

The bridge drops unknown inputs, unbounded or slow stdin, and malformed session
IDs. It stores no prompts, commands, transcript locations or configuration
secrets; the index provides card text. A validated bundle ID is an app-level
activation hint, not a reason to launch a shell or send keys. Sensitive paths
are omitted before serialization. TTY, terminal-session ID and tmux pane
metadata are optional. Store only the presence of a tmux session, not the
socket path in its environment; a shell's parent PID is not a verified agent PID.
Precise tab/split targeting still requires the separate signed Jump experiments.

## Reproduce

`swift test --package-path Packages/AgentDashKit --filter ADBridgeKitTests`
covers file ownership, malformed/oversized/unknown records, stale records,
symlink rejection, event consumption, watcher invalidation, and config
restoration including intervening user changes. `Tools/island/test-connected.py`
compiles the production command bodies with a disposable home-directory
binding. It runs both tools as real subprocesses, inspects output and spool
records, and measures 40 silent notifications. The shipping binaries have no
profile override. This harness does not run real agent tools or make any
permission decisions. Native event-to-panel latency and terminal activation
must be measured on the integrated App.

A normal Xcode build puts two independent Mach-O files in `Contents/Helpers`.
Verify the final **Developer ID** app/ZIP using [the release procedure](../RELEASE-VERIFY.md)
and `--island-helpers`. A correctly hardened ad-hoc binary proves neither the
shipping Team ID nor notarization.
