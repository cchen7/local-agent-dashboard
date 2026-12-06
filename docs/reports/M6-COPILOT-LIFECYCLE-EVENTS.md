# M6 EXP-I1 — Copilot CLI lifecycle callbacks

GitHub Copilot CLI 1.0.89 ran on macOS 27.2.1 with `COPILOT_HOME` pointing to
a disposable configuration and `COPILOT_AUTO_UPDATE=false`, in a disposable
working folder. The user's own `~/.copilot` was not used. The real service ran
invented prompts. A logging-only command hook in
`$COPILOT_HOME/hooks/*.json` was registered for all 13 events the CLI
accepts. It saved stdin, printed nothing and exited 0. The interactive runs
used a detached terminal multiplexer. Only field names and values needed here
are recorded; paths, identifiers and text are omitted or replaced.

Payloads use camelCase `sessionId`, millisecond `timestamp` and `cwd`.

## Observed sequences

| Situation | Callbacks in order |
|---|---|
| Interactive launch, before any prompt | none |
| First prompt of a new session | `userPromptSubmitted` → `sessionStart` (`source: "new"`, `initialPrompt`) about 20 ms later |
| First prompt after `--resume` | a `sessionEnd` (`reason: "user_exit"`) for an unused session ID at launch; on the prompt, `userPromptSubmitted` → `sessionStart` (`source: "resume"`) about 20 ms later |
| A tool that needs permission | `preToolUse` → `permissionRequest` → `notification` with `notification_type: "permission_prompt"`, `hook_event_name: "Notification"` and `title: "Permission needed"` |
| The user allows it | `postToolUse` → `agentStop` (`stopReason: "end_turn"`) |
| The user cancels with Escape | none |
| A failing tool | `postToolUseFailure` (`error`) → `agentStop` |
| Six minutes idle after a turn | none |
| Model error (prompt over the model limit, print mode) | `errorOccurred` (`errorContext: "model_call"`, `recoverable: true`) once per retry, six times; no `agentStop`; then `sessionEnd` (`reason: "error"`) |
| An unavailable `--model`, or an unreachable service before the session | none; the CLI exits before creating a session |
| `/exit` | `sessionEnd` (`reason: "user_exit"`) |

## Consequences for Connected

- `sessionStart` is not the first callback. It follows the prompt that
  created or resumed the session, so a start within a few seconds after a
  Copilot prompt must not hide that prompt. It still carries the terminal
  evidence of a new lifecycle.
- `notification` with `permission_prompt` has the same meaning as Claude
  Code's: the CLI shows its own prompt and may be waiting. Cancelling produces
  no later callback, so the indexed transcript must also be able to clear it.
- `agentStop` ends a turn immediately.
- `errorOccurred` repeats for each retry and reports every attempt as
  recoverable. It is not a turn boundary and is not registered.
- An unused session ID can end without having started; it is never shown.

## End to end with the bridge

The same CLI then ran with the five registered callbacks pointing to helpers
built from this branch and bound to a disposable profile, like
`Tools/island/test-connected.py`. One session produced, in the spool:
`prompt_submit`, `session_start` 32 ms later with terminal evidence,
`notify_permission` when the CLI asked to create a file, `turn_stop` after it
was allowed, then for a second command `prompt_submit` and
`notify_permission`, nothing after Escape, and `session_end` on `/exit`.
Records held only the kind, session ID, time and installation; the session
journal kept the start and the latest record.
