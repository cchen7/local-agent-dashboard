# M6 I3 — Native Claude Code CLI permission control (EXP-I2)

The installed Claude Code CLI **2.1.337** ran in an isolated pseudoterminal.
A developer-only loopback responder returned a fixed Messages tool call to
write one marker inside the disposable workspace. It used an invented bearer
credential and made no model requests. Neither the App nor the bridge ran.
The CLI could read its own fixture, could not read a sibling file, and was
denied a connection to another listening loopback port by its process
sandbox. No normal Claude configuration or hooks were changed.

| Case | What was actually observed |
|---|---|
| No test hook, demo-mode startup | The real CLI displayed its native file-creation prompt and one-time Yes / No options. The marker remained absent for the 2.068 s observation at the prompt. After one explicit test choice of Yes in that terminal, the marker contained the expected bytes and the responder saw the tool result. |
| Empty-output hook configured, demo-mode startup | The same prompt and before/after marker check worked. The CLI debug log said it skipped `PermissionRequest:Write` because workspace trust had not been accepted; the hook command produced no receipt. This is **not** an empty-output fallback result. |
| Normal startup, disposable workspace | The CLI displayed the workspace trust dialog. The run did not establish accepted trust, sent no tool decision, and the responder received no tool request. Do not infer a production or managed-policy refusal from this result. |
| Hook release JSON and timeout | Not tested in an accepted workspace. |

The official [gateway documentation](https://code.claude.com/docs/en/llm-gateway-connect)
describes the environment-only gateway credential. The [hook reference](https://code.claude.com/docs/en/hooks)
describes the permission event and decision output. The documentation is
current, not an archived 2.1.337 version; the results above come from the
running CLI, not an inference from the documentation.

The positive control makes the marker a usable execution witness. It does
not qualify any blocking hook. The next run must obtain native trust for a
disposable workspace and verify both a matching hook receipt and the same
prompt/marker behavior for empty output, explicit release and timeout.
The remaining bridge failures, live-provider compatibility, other client
surfaces and shared-file registration are separate gates. Respond stays off.
