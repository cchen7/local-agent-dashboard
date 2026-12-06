# M6 EXP-I1 — Claude Code lifecycle callbacks beyond start, prompt and end

Claude Code CLI 2.1.337 ran on macOS 27.2.1 in an isolated `CLAUDE_CONFIG_DIR`
with a disposable working folder. Session persistence stayed inside that
configuration, and the user's own `~/.claude` and `~/.claude.json` were not
modified. Three content comparisons of `~/.claude.json` before and after
isolated runs found no change. The real service was used with a small model
and invented prompts. A logging-only command hook saved stdin, printed nothing
and exited 0 for each event. The interactive runs used a detached terminal
multiplexer in manual permission mode, which 2.1.337 offers after its new
default auto mode. Only field names and values needed here are recorded;
paths, identifiers and text are omitted or replaced.

## Observed sequences

| Situation | Callbacks in order |
|---|---|
| Interactive start | `SessionStart` (`source: "startup"`, `model`) |
| Prompt | `UserPromptSubmit` (`prompt_id`, `permission_mode`, prompt text) |
| A tool that needs permission | `PreToolUse` → `PermissionRequest` → `Notification` with `notification_type: "permission_prompt"` and `message: "Claude needs your permission"` |
| The user allows it in the terminal | `PostToolUse` → `Stop` → `SubagentStop` |
| The user chooses No in the terminal | none; the CLI shows "Interrupted" |
| A read-only command allowed without a prompt | `PreToolUse` → `PostToolUse` → `Stop` → `SubagentStop` |
| A failing tool | `PostToolUseFailure` (`error`, `is_interrupt: false`) → `Stop` |
| About 60 s idle after a completed turn | `Notification` with `notification_type: "idle_prompt"` and `message: "Claude is waiting for your input"` |
| Idle after a denied or interrupted turn | no `idle_prompt` within 3 minutes |
| Escape while the reply streams | none after `UserPromptSubmit` |
| API error (print mode, rejected model) | `StopFailure` (`error: "unknown"`, `last_assistant_message` with the API error) → `SessionEnd` |
| `/exit` | `SessionEnd` (`reason: "prompt_input_exit"`) |

Every callback after start carried `session_id` and the turn's `prompt_id`.
`Notification` carried no tool identifier. `Stop` and `StopFailure` carried
`last_assistant_message`. `SubagentStop` followed ordinary turns with an empty
`agent_type`, so it is not a turn boundary.

## Consequences for Connected

- `Notification` with `permission_prompt` is a non-blocking signal that the
  session waits for a terminal decision. It does not say when the decision
  happened: allowing produces later callbacks, but choosing No or pressing
  Escape produces none. The waiting state must also clear when the indexed
  transcript records activity after the notification.
- `Stop` marks the end of a turn immediately; `StopFailure` marks an API
  failure. Neither replaces the indexed transcript for card text.
- `idle_prompt` is a reminder that the user's turn has started; it is not a
  permission request.
- No new callback carries a decision, and none of these entries is blocking.
  Printing nothing and exiting 0 leaves the native terminal flow unchanged.

The bridge records only the event kind and the session identifier for these
callbacks; it stores no prompt, message, tool input or error text.

## End to end with the bridge

The same CLI then ran with the six registered callbacks pointing to helpers
built from this branch and bound to a disposable profile. One session
produced `session_start`, `prompt_submit`, `notify_permission` when the CLI
asked to create a file, `turn_stop` after it was allowed, and `session_end`
on `/exit`. Records held only the kind, session ID, time and installation.
