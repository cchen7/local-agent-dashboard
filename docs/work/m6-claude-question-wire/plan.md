# M6 I3 — Qualify the CLI question and its response before wiring the Island

Branch: `docs/m6-claude-question-wire` · EXP-I1/I2, ISL-30–31, SPEC §19.

Use the pinned Claude Code CLI, a fixed loopback provider, native attached
PTY and fresh disposable settings. Compare a native answer to the same
explicit test answer through a per-invocation hook, if available. Record
which callback actually fires, which question/answer fields cross the wire,
and whether no decision or timeout leaves the native questionnaire pending
without producing a tool result. Check the provider result content; a
callback or a change of window alone does not demonstrate a delivered answer.

Begin with one synthetic `AskUserQuestion`. Keep plan exits, real providers,
personal settings, ordinary App integration and production Respond out of
scope. Preserve first failures and the exact binary identity. Record results
and unresolved boundaries before asking for independent exact-head review.

## Evidence

[The pinned CLI report](../../reports/M6-CLAUDE-QUESTION-WIRE.md) records the
native comparison, matching results in the local transcript and provider
request, empty output, real timeout, and the explicit ask-rule negative
control. It identifies each boundary this test does not qualify.
