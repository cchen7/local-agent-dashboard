# M6 I2 — Verify Connected recovery after an abrupt exit

Branch: `docs/m6-connected-crash-recovery` · SPEC §19.2–3, BR-1/BR-2 and ISL-73.

Use the packaged Developer ID helpers and the signed SyntheticQA app
over the same private spool. Suspend the verified reader until its
heartbeat is stale and check that its lease is still exclusive.
Abruptly terminate only that reader, verify release of the kernel lock
and exact writes while the app is absent, then relaunch from the
existing folder grant. Verify backlog consumption, recovery of live
sessions without the ended card, a new advancing heartbeat, graceful
Quit and restored fixture configuration.

Retain the no-symlink guard and any refused preflight. This is native
non-blocking integration evidence, not the ordinary App's clean-account
start or an actual Respond request. This report changes no runtime or
permission. Obtain independent review of the final SHA before merging.
