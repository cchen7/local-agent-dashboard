# M6 I3 — Native Claude Code CLI permission fallback (EXP-I1/I2)

The installed Claude Code CLI **2.1.337** ran in an isolated pseudoterminal.
A developer-only loopback responder returned a fixed Messages tool call to
write one marker inside the disposable workspace. It used an invented bearer
credential and made no model requests. Neither the App nor the bridge ran.
The CLI could read its own fixture, could not read a sibling file, and was
denied a connection to another listening loopback port by its process
sandbox. No normal Claude configuration or hooks were changed.

## Observed fallback in an attached terminal

An attached client drove the normal workspace trust prompt in five
independent temporary profiles. Demo mode was off. The hook received
`PermissionRequest` for `Write`, with the expected session ID, permission
mode and marker input. The test only answered after the native prompt,
the exact hook outcome in the client's log and an absent marker had
all been observed.

| Case | Outcome observed in the client | Wait without a write | Result of the test action |
|---|---|---:|---|
| No hook | Built-in Yes / No permission prompt | 2.117 s at prompt | One-time Yes wrote the exact marker and returned a tool result. |
| Empty output | Command exited 0 with no decision | 2.065 s after observed outcome | One-time Yes wrote the marker and returned the result. |
| Explicit release fixture | Command exited 0; client parsed `{"continue":true}` without a permission decision | 2.112 s after observed outcome | One-time Yes wrote the marker and returned the result. |
| Hook timeout | Client logged cancellation after a configured 1,000 ms timeout; observed command time 1,008 ms | 2.120 s after observed outcome | One-time Yes wrote the marker and returned the result. |
| Hook timeout; no answer | Same timeout and native prompt | 5.012 s after observed outcome | Stopped the test terminal without an answer; no marker or tool result. |

The native prompt was already visible before the runner observed the
hook outcome, including in the timeout case. This is evidence that the
prompt remained usable and that the tool stayed stopped. It does not
mean the prompt first opened at the timeout. The release fixture is a
generic no-decision hook result, not an Island response file.

These are real CLI observations with fixed local replies, for one
`Write` path and one exact client build. No bridge or App participated.
The installed helper still has no blocking route. Real provider behavior,
question and plan events, production bridge failures, other client
surfaces and shared-file registration are separate gates; Respond stays off.

## Earlier no-hook and untrusted controls

| Case | What was actually observed |
|---|---|
| No test hook, demo-mode startup | The real CLI displayed its native file-creation prompt and one-time Yes / No options. The marker remained absent for the 2.068 s observation at the prompt. After one explicit test choice of Yes in that terminal, the marker contained the expected bytes and the responder saw the tool result. |
| Empty-output hook configured, demo-mode startup | The same prompt and before/after marker check worked. The CLI debug log said it skipped `PermissionRequest:Write` because workspace trust had not been accepted; the hook command produced no receipt. This is **not** an empty-output fallback result. |
| Normal startup, disposable workspace | The CLI displayed the workspace trust dialog. The run did not establish accepted trust, sent no tool decision, and the responder received no tool request. Do not infer a production or managed-policy refusal from this result. |
| Hook release JSON and timeout | Not run in an accepted workspace in this earlier set. |

The official [gateway documentation](https://code.claude.com/docs/en/llm-gateway-connect)
describes the environment-only gateway credential. The [hook reference](https://code.claude.com/docs/en/hooks)
describes the permission event and decision output. The documentation is
current, not an archived 2.1.337 version. The table reflects executed CLI
behavior, not an inference from the documentation.
