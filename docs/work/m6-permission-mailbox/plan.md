# M6 I3 — Private permission mailbox inside an isolated CLI test

Branch: `feature/m6-permission-mailbox` · SPEC §19.2/19.3, BR-3, SEC-9.

Bind each permission request to one private spool, a random request ID
and the current App heartbeat owner. Only a matching owner-only response
can produce a decision, at most once and before the deadline. Missing or
stale heartbeat, replaced directories, invalid response, explicit release
and expiry return no decision. Keep source payloads and tool arguments out
of the mailbox. Preserve the existing non-blocking helper and installer.

Use a separate signed qualification executable and the real Claude Code
CLI fixture from EXP-I2; do not register or enable a production hook. Verify
explicit test allow/deny and the native prompt with no tool execution when
responses are missing/invalid or the fixture reader stops. Record which
failure controls were actually exercised and the remaining production,
provider and shared-registration gates. Require independent final-head review.
