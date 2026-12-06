# M6 · Codex CLI permission fallback

The installed arm64 Codex CLI **0.173.0** accepted a trusted
`PermissionRequest` hook for one explicit, disposable shell approval. When
that hook supplied no decision, the terminal still asked the user. Nothing
ran while the question was unanswered. This is qualification evidence
for one CLI surface, not a packaged Agent Dashboard feature.

The tested executable SHA-256 was
`c1b28ffe0db1902e6b4e0c8c7df8c028cd0f4509e248ed13e0008bd3923df6f2`.
The [source tag for 0.173.0](https://github.com/openai/codex/tree/rust-v0.173.0)
documents the matching approval path. The probe used a fresh CLI subprocess,
private config and workspace, and fixed loopback Responses replies. The
test sandbox rejected another loopback port and reads outside the fixture.
No existing Codex profile, credentials, desktop session or provider was used.

## What ran

A fixed shell tool call requested native confirmation and could only
write a marker in the disposable test location. The four rows below ran
in the real CLI terminal UI. Separate app-server stdio checks verified
the approval request after timeout and after the scoped empty hook.
The terminal UI's automatic title request received fixed text; it did
not provide a tool call or result.

| Hook behavior | Observed outcome before any answer |
|---|---|
| No hook | Native confirmation, no marker and no tool result. |
| Exit with empty stdout | A matching hook ran; native confirmation remained, with no marker or tool result. |
| Exit with a continue response and no decision | The CLI presented native confirmation, with no marker or tool result. |
| Exceed a one-second hook timeout | In the terminal UI the question was visible about 1.06 seconds after hook entry, without a marker or tool result. Separately, stdio reported `hook/completed` with a one-second timeout, followed by `item/commandExecution/requestApproval`. |

The matching callback used event `PermissionRequest` and tool name
`Bash`. It supplied `session_id`, `turn_id`, `cwd`, `permission_mode`,
`model`, a transcript path and a `tool_input` object containing
`command` and `description`. It did not supply `tool_use_id`. These are
the fields observed for the single shell approval, not a schema claim
for other tools.

## One invocation

The app-server also listed the same inert hook when declared only in one
CLI invocation's configuration overrides. It was initially untrusted;
adding its exact discovered trust hash to that invocation made it trusted.
A second subprocess with the same disposable home and no overrides listed
no hook. The terminal UI using the per-invocation settings still presented
native confirmation after empty hook output, without writing or sending a
tool result. In a separate positive control, the runner selected the
one-time native approval on the exact expected prompt in the disposable
terminal. Only then did one marker and one tool result appear.

This does not qualify a blocking entry in any shared config, Codex desktop,
other tools or CLI versions, or a real model provider. A packaged Respond
path still needs its own process and request binding, explicit decisions,
failure and permission-race tests, and exact signed App acceptance.

## 0.174.0

Repeated on 2026-12-06 for Homebrew Codex CLI **0.174.0** (arm64, Developer
ID `2DC432GLL2`, code-directory hash
`210255e0490ae2adec1210cf3c40fb558e0ef5e7`). The checks ran the real terminal
UI, started through `/opt/homebrew/bin/codex` exactly as the reminder launch
does (`--no-daemon -c hooks=…`). They used an isolated `CODEX_HOME`, an API-key
login, `approval_policy = "on-request"` with a read-only sandbox, a disposable
workspace and invented prompts. The declared callbacks were test-only scripts
that saved their input. No personal Codex profile was used.

| Check | Observed |
|---|---|
| Declaration with the trust hash computed as the product does | No "Hooks need review"; the callback ran. Nothing was written to `config.toml`. |
| Same declaration with a wrong hash (control) | "Hooks need review: 1 hook is new or changed". Skipping kept it from running. |
| Callback fields | Same names as 0.173.0. Top level: `cwd`, `hook_event_name` (`PermissionRequest`), `model`, `permission_mode` (`default`), `session_id`, `tool_input`, `tool_name` (`Bash`), `transcript_path`, `turn_id`. `tool_input` holds `command` and `description`. |
| Empty output | Native question; the marker absent until **Yes**, then present. |
| Callback outlives its 4-second timeout | "Hook failed: hook timed out after 4s", then the native question about 4.6 s after the callback started. Esc left no marker. |
| Direct parent of the callback | The Codex process itself. Its arguments start with `/opt/homebrew/bin/codex --no-daemon -c hooks={PermissionRequest…`; its image is the 0.174.0 Caskroom binary. |
| Trusted `hooks.json` entries in the same session | Codex asked to review only the two file entries; trusting them persisted only those. `UserPromptSubmit` (file), `PermissionRequest` (launch), approval, then `Stop` (file) all ran. |

When preparation is refused, the copied command printed the reason and
started `/opt/homebrew/bin/codex` with no arguments. The refusal cases were
an unverified build and an App that is not holding the reminder reader.
