# M6 I3 — Observe Claude Code CLI permission fallback with fixed local replies

Branch: `docs/m6-claude-cli-permission-fallback` · SPEC §19, EXP-I1/I2.

Use the installed CLI in an owned pseudoterminal and an isolated, disposable
configuration with a synthetic Write marker. The developer-only responder
listens on a single loopback port and emits fixed Messages frames. Confine the
CLI to that port and the disposable files. Do not use any real credentials,
call a model, modify the actual user's profile, or change the shipped app.

Distinguish a no-hook positive control from invoked empty-output,
no-decision JSON and command timeout cases. Require both the native prompt
and an absent marker before a one-time test answer; record what happened to
the marker afterwards. Publish only sanitized case results and limits.
This does not qualify shared hook registration, live-provider behavior or
any desktop client. Obtain independent review of the final SHA before merge.
