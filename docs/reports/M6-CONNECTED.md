# M6 I2 — non-blocking local events

Only non-blocking callbacks observed in I0 are offered: start, prompt and end for both CLIs, plus
permission notices and turn ends (Claude Code's `Stop` and `StopFailure`, Copilot's `agentStop`;
EXP-I1 for [Claude Code](M6-CLAUDE-LIFECYCLE-EVENTS.md) and [Copilot CLI](M6-COPILOT-LIFECYCLE-EVENTS.md)). No permission,
question, plan, deny/allow or timeout decision is registered. Claude callbacks
inherited by Grok are ignored. The installer does not ask for agent credentials
or launch an agent; unsupported clients stay in Observe. Registration of
personal callbacks is not evidence that a desktop app consumes them.

## What the user runs

Settings › Island can install, update and uninstall with the same installer
code after a preview and confirmation (DEV-161). The commands below refer to
the installed App's actual location; Settings can also copy them.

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
only its own callbacks. After the last managed agent is uninstalled, the
installer compares stable links to its recorded targets so a moved App
can be reinstalled. It leaves links with other targets in place.
The installer alone owns the small receipt under its private
`installer/` directory. The App and notification bridge contain no config
editor. Do not use an ancestor-symlinked path for the spool.

Status checks the actual executable pair and both stable links. A confirmed
reinstall repairs missing links; a displaced owned symlink is backed up before
repair. A conflicting regular file is never replaced. On uninstall, a Copilot
entry shared with a user-added PowerShell action retains that action; a
customized handler that cannot be separated safely requires manual reconciliation.

## App integration

`IslandSpool(selectedDirectory:hostHome:)` pins the authorized spool. Acquire
the exclusive reader lock before opening `changes()`; that lease owns
consumption, snapshots, pruning and heartbeat updates. The heartbeat is a
liveness signal. Its expiration does not let a second live process consume
events while the first still holds the lock. The operating system releases
the lock on process exit. Drain batches until `hasMore` is false and store
the rejection and unknown-version counts. The snapshot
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

The installer places a registration ID in the installed command and status
record. Reconciliation checks it on every event and partitions checkpoint
directories by registration and session. Revocation clears live state, and
installing again uses a fresh ID. A late callback bearing the previous ID
cannot revive the old session or overwrite the new checkpoint.
If uninstall is interrupted after revocation, status stays unavailable for
that registration. Finish uninstall before installing a fresh registration.

Each session has a private checkpoint directory. Concurrent helpers publish
separate immutable checkpoints and remove superseded ones only after newer
records exist. An end or a newer start without a hint clears the old terminal
and directory, even if it is delivered after a prompt. The App uses the start's
own 24-hour validity and ignores hints copied into queued prompts by older
helpers. An invalid event that cannot be removed is counted and
skipped on subsequent batches until that filesystem object changes.

The bridge drops unknown inputs, unbounded or slow stdin, and malformed session
IDs. It stores no prompts, commands, transcript locations or configuration
secrets; the index provides card text. A bundle ID alone does not authorize
Jump. The hook records the PID and kernel start time only when its same-user
ancestry includes the matching App executable. Jump checks both before
activation. A same-real-user macOS login process can provide a kernel parent
link, but is never a target itself. The index's privacy verdict takes precedence over a hook's old
directory, including for a Connected-only card. Sensitive paths
are omitted before serialization. TTY, terminal-session ID and tmux pane
metadata are optional. Store only the presence of a tmux session, not the
socket path in its environment.
Precise tab/split targeting still requires the separate signed Jump experiments.

## Native latency with 30 running sessions

On macOS 27.2.1, the signed SyntheticQA build of `2792215` matched the
running and build inputs of `main@e2eed60`. The bridge used the production
command and spool writer compiled with a QA-only home binding. The test
used a disposable spool and did not install real hooks.

| Measurement | Samples | p95 | Maximum |
|---|---:|---:|---:|
| Prompt notification launch to the target card and updated 30-running count in the native Monitor | 32 | 96.28 ms | 97.19 ms |
| SessionStart process launch to exit | 32 | 9.08 ms | 9.48 ms |
| UserPromptSubmit process launch to exit | 32 | 8.33 ms | 13.32 ms |
| SessionEnd process launch to exit | 32 | 9.45 ms | 10.63 ms |

The visible measurement includes the per-event test sandbox launcher and
the AX observation of the card inside the panel, with 29 running sessions
before the measured prompt. The exit measurements ran separately with
no App process and with the test sandbox already inherited, so they do
not include a new sandbox launcher for each event. This covers the
tested non-blocking lifecycle path, not Respond, burst delivery or real
client wait time.

## Idle after the first folder grant (NFR-I4)

On macOS 27.2.1, the signed SyntheticQA control (`2792215`, with the same
runtime and build inputs as `main@19febbb`) used 1.6662% and 1.7421% of one
core with a Connected reader and no visible Island. Both runs measured the
same process that first granted its disposable folder, after closing Settings.
A reopened bookmark alone did not reproduce the excess. A process sample of
the failing path showed SwiftUI formatting relative dates after Settings
closed. The installer report and last event now show fixed local timestamps.

The signed fix (`467ec5f`) passed fresh-process runs in Disabled → Observe →
Connected and then the reverse order. Each measurement used roughly 20 seconds
of process CPU and peak physical footprint with Settings closed and no visible
Island panel. Memory deltas compare each mode with Disabled in the same round.

| Round | Disabled CPU | Observe CPU / added memory | Connected CPU / added memory |
|---|---:|---:|---:|
| 1 | 0.0475% | 0.0399% / 0.148 MB | 0.1446% / 16.499 MB |
| 2 | 0.0419% | 0.0975% / 13.812 MB | 0.1565% / 14.680 MB |

Both Connected runs confirmed the exact disposable directory in the native
picker, observed an advancing heartbeat during the sample and verified that
normal Quit removed it. A separate native check matched both distinct
timestamps to the fixture in the English Settings UI. All enabled samples
were below 0.5% CPU and 30 MB added memory. These idle runs used no real hooks
or agent profiles and did not measure active cards, Respond or other hardware.

## Packaged Developer ID helpers (BR-1)

The arm64 Release package built from `c673ddaf878b707676bf0b80a4bd4f2114d2aee4`
passed strict signature verification after extraction. The App and its two
helpers had matching Developer ID Team IDs, Hardened Runtime and secure
timestamps. The helper IDs, entitlement sets, system-only dynamic linkage,
and extracted executable bytes matched the package checks.

The extracted helper binaries then ran unchanged inside a disposable home
with real-profile reads, writes outside the fixture and network access
blocked. A synthetic counterexample confirmed that the process could not
read or overwrite a sibling file. A separate path test confirmed that
Foundation resolved the chosen fixture home to the exact private directory.

| Case | Observed result |
|---|---|
| Dry-run and decline | Both proposed profiles; neither changed the fixture. |
| Install and repeat | Installed Claude Code and Copilot CLI lifecycle hooks. Repeating install preserved bytes, inodes and modification times. |
| Bridge through installed link | Start, prompt and end for each profile exited silently and produced exactly six private records. |
| Uninstall | Restored the original Claude bytes, removed the originally absent Copilot hook file and the owned helper links, and preserved the unrelated file. |
| Symlinked home spelling | The same signed installer refused a fixture resolved through the `/tmp` symlink and wrote nothing. |

These are packaged-helper results on macOS 27.2.1 using synthetic profiles
in a non-aliased directory. No real agent was invoked, and the ordinary App
was not launched. This is separate from notarization, Gatekeeper assessment,
and running the full App in a clean macOS account.

## Packaged bridge timing (BR-2, BR-4, NFR-I3)

The Developer ID package built from `75cded72f4201f69928409da5c1341d563b5c66f`
passed BR-1 and was used unchanged in three independent disposable homes
on macOS 27.2.1. Each run installed the fixture hooks, then invoked the
packaged bridge through the installed link for 384 sequential callbacks
and 192 callbacks across four workers. Each cohort covered start, prompt
and end for both supported agents. The offline sandbox was already
inherited. The monotonic timer covered process launch, exit and result
collection from the parent, with no App reader or new sandbox process
per event.

| Run | Sequential p95 / max | Sequential above 50 ms | Four-worker p95 / max |
|---|---:|---:|---:|
| Initial | 13.42 / 157.09 ms | 2 of 384 | 9.59 / 10.86 ms |
| Instrumented repeat | 9.33 / 17.94 ms | 0 of 384 | 10.08 / 14.50 ms |
| Original method repeated | 9.29 / 24.27 ms | 0 of 384 | 10.02 / 11.27 ms |

All 1,728 valid calls exited silently and produced exactly their expected
private records. The timing runs' malformed and other negative samples
produced no records. A valid payload with stdin held open returned silently
without a record; the parent's measured wait was under 48 ms in all three
runs. Each run restored the synthetic configuration on uninstall.

Separate paired controls on the same package produced seven private records
from seven accepted variants and none from the seven rejected variants.
They covered the wrong registration ID, each Grok environment marker, an
unsupported callback name, valid JSON at 256 KiB versus one byte over,
stdin with and without EOF, and malformed JSON. Both members of each pair
were silent.

The original sequential run exceeded 50 ms at 67.61 ms and 157.09 ms.
Neither overrun recurred. The instrumented repeat measured 5.79 ms p95
child CPU in the sequential cohort, but it does not explain the earlier
outliers, which were not instrumented. The initial result remains a
failure of the observed 50 ms bound. This evidence does not measure live
client wait time, App display latency or any blocking Respond hook.

The [alternating packaged comparison](M6-PACKAGED-BRIDGE-EXIT.md) repeats this
workload on the older package and on the current notarized package. It
measures launch, input, wait and collection separately, and records the
new four-worker outliers without attributing the two original overruns.

## Storage failure and recovery with the packaged bridge

The ordinary arm64 Developer ID package built from reviewed main
`23a76fcabe8993ab16bf3b575210569937433ff9` repeated the local
576-call run and seven pairs through its installed link. A separate
test placed the synthetic home on a disposable 24 MiB HFS+ image.
Only that image was filled; an independent write probe confirmed
`ENOSPC` on the same filesystem.

| Condition | Observed behavior |
|---|---|
| Full volume | The valid non-blocking callback exited 0 with no output. Neither the committed queue nor the recovery journal changed. |
| Blocks available again | After verifying free blocks and an actual write in the original event directory, the same prompt produced one queue record and its recovery copy. |
| Missing spool | Temporarily moving the fixture spool caused a silent exit 0. The spool was not recreated and its retained records were unchanged. |
| Spool restored | The same end callback published its private record. The packaged installer then restored the fixture configuration and removed its owned link. |

One earlier immediate recovery attempt produced no record; readback
showed that neither half of the event had been committed. Additional
controls observed that free blocks were not always available immediately
after unlinking the filler. The verified recovery run waited for free
blocks and proved a write before invoking the bridge. This is actual
failure/recovery behavior, not an unconditional recovery or timing claim.
Some storage-fault samples exceeded 50 ms including their per-call
sandbox launcher. No real client, ordinary profile, or blocking hook was
used. The disposable images were verified detached.

Separately, Apple accepted notarization of the App-only ZIP for that
revision. The re-archived App with the stapled ticket passed
`check-release-package --island-helpers --assess`; the signed helper
executables were unchanged from the local tests. No release was published.
The host distribution result does not verify launch or reopen in a
clean account.

## Native reader suspension and abrupt-exit recovery

The notarized package's exact Developer ID helpers and a signed
SyntheticQA build for the same runtime source used the same private spool.
The helper's no-symlink home path and the App's chosen folder were
verified to address the same directory. The native picker completed
the initial grant.

- A live reader drained the initial events and showed two Connected
  cards. After suspending that exact test process, its heartbeat aged
  past five seconds, but a nonblocking lock probe still found the
  lease held. The helper queued a valid prompt during suspension.
- Force-terminating that process released its kernel lock without
  clearing the stale heartbeat. Three more exact records landed
  while the App was absent. The bridge did not change the heartbeat.
- The same App reopened from the saved grant without a new folder
  selection. It drained the four queued records, showed the surviving
  and new sessions but not the ended one, and advanced a fresh
  heartbeat. It reacquired the same lock inode. Normal Quit cleared
  the new heartbeat, and uninstall restored the fixture configuration.

The lock probe measured kernel ownership without launching a competing
App instance. This used synthetic sessions; ordinary clean-account
startup and blocking Respond still require separate evidence.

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
