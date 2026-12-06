# M6 EXP-I1 — Codex CLI lifecycle callbacks

Codex CLI ran on macOS 27.2.1 with `CODEX_HOME` pointing to a disposable
configuration, signed in with an API key from the environment, in a disposable
working folder. The user's own `~/.codex` was not used. The real service ran
invented prompts. A logging-only command hook in `$CODEX_HOME/hooks.json` was
registered for 12 events. It saved stdin, printed nothing and exited 0. The
interactive runs used a detached terminal multiplexer with
`-a on-request -s read-only`, so that escalated commands asked first. Only
field names and values needed here are recorded; paths, identifiers and text
are omitted or replaced.

The first run used 0.173.0. Its startup update prompt accepted a keystroke
meant for the conversation and upgraded the Homebrew installation, so the
remaining runs used **0.174.0**. Isolated profiles now set
`check_for_update_on_startup = false`.

## Trust

At the first launch after `hooks.json` changes, Codex lists the new or changed
hooks and offers to review them, trust all, or continue without them; untrusted
hooks do not run. Trusting writes
`[hooks.state."<file>:<event>:<group>:<handler>"] trusted_hash` into that
profile's `config.toml`. Appending a group after existing ones left the
existing hooks trusted: only the four appended hooks needed review.

## Observed sequences (0.174.0)

| Situation | Callbacks in order |
|---|---|
| Interactive launch, before any prompt | none |
| First prompt | `SessionStart` (`source: "startup"`, or `"resume"`) about 20 ms before `UserPromptSubmit` (`turn_id`, prompt text) |
| Turn end | `Stop` (`turn_id`, `last_assistant_message`, `stop_hook_active`) |
| A command that needs approval | `PreToolUse` → `PermissionRequest` (`tool_name: "Bash"`, `tool_input`); with no hook output the CLI shows its own question |
| The user approves | `PostToolUse` → `Stop` |
| The user presses Escape at the question | `Interrupt` (`turn_id`); the CLI shows "Conversation interrupted" |
| `/exit` | none |
| Ctrl-C to quit | `SessionEnd` (`reason: "other"`) carrying an **older** session ID, not the current one |

Every callback carried `session_id`, `cwd`, `transcript_path`, `model` and
`permission_mode`; it matches the rollout file's session ID and the indexed
session. No `Notification` event exists. A 5-second timeout on `Interrupt`
was clamped to 3 seconds with a startup warning.

## Consequences for Connected

- `SessionStart`, `UserPromptSubmit`, `Stop` and `Interrupt` are reliable
  non-blocking signals: start (with terminal evidence), prompt, and the end of
  a turn, with or without a reply.
- `SessionEnd` is not registered: it is missing on `/exit` and can name a
  different session.
- `PermissionRequest` is not registered in the shared file. A non-deciding
  entry kept the native question here and on 0.173.0 (EXP-I2), but the same
  file can reach clients that were not tested.

Hooks were enabled by default (`codex features list`: `hooks stable true`);
no `config.toml` setting was needed.

## End to end with the bridge

The same CLI then ran with the four callbacks pointing to helpers built from
this branch and bound to a disposable profile. The entries were those the
installer wrote, with only the helper path made absolute, and produced no
startup warning. One session produced
`session_start` (terminal captured), `prompt_submit` 17 ms later,
`turn_stop` after an approved command, then `prompt_submit` and `turn_stop`
when a second question was cancelled with Escape.
