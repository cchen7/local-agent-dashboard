# M6 I3 — Witness Claude CLI fallback after a real hook runs

Branch: `docs/m6-claude-verified-fallback` · SPEC §19, EXP-I1/I2, SEC-9.

Use the installed CLI with fixed loopback replies, an invented credential
and a disposable configuration. Drive the native workspace trust prompt
in an attached, isolated terminal. In separate sessions, catch the actual
PermissionRequest event and its outcome for exit zero with no output,
no-decision JSON and command timeout. Verify a native permission prompt and
an absent execution marker after each outcome, before any explicit test
answer. Include a no-hook control and an unanswered timeout control.

Publish only sanitized results. The test does not qualify shared hook
registration, a remote provider or other client surfaces. It changes no
runtime code, permissions or installed hooks. Obtain independent review
of the final SHA before merging.
