# M6 I3 — Qualify invocation-scoped Claude CLI hook registration

Branch: `docs/m6-invocation-scope` · EXP-I1/I2/I5, SPEC §19.1, ISL-20.

Check whether a blocking test hook passed only through `--settings` stays
within that invocation of the pinned Claude Code CLI. Run concurrent opted-in
and non-opted clients with the same disposable user configuration and workspace.
A shared, non-blocking prompt hook must run once for each session. Record entry
into the permission command before the signed test helper validates input.

- Hold the non-opted client at its native Write prompt throughout one explicit
  decision in the signed SyntheticQA panel. Its tool must not run, and the
  permission command must never receive the non-opted session.
- Launch a new non-opted client with the same configuration. It must consume the
  shared prompt hook, show its native prompt, and stay unanswered and unexecuted.
- Compare shared settings bytes and directory identity. Pin fixture ports, tool
  paths, session IDs and receipt counts. Add a positive sensitivity control if
  needed to prove an invocation rejected by the helper would still be visible.

Only the disposable fixed-response fixture may register the hook. Do not write
personal settings, enable Respond or claim evidence for other versions, tools,
providers or clients. Keep raw transcripts and private artifacts local. Run SDM
and get an independent verdict on the exact candidate before integration.

## Evidence

[Five attached CLI runs and their signed App control](../../reports/M6-CLAUDE-INVOCATION-SCOPE.md)
record the overlap, second non-opted launch during the pending request, restart
and sensitivity control. The cold onboarding theme write is separated from the
scope comparison. This is a documentation-only qualification slice.
