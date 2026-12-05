# M6 I3 — Bind a scoped Respond permit to the explicit launch

Branch: `feature/m6-respond-invocation-binding` · EXP-I5, SEC-9, SPEC §19.
Base: the merged pinned CLI caller check.

Test a disposable launch that prepares its own private `--settings` file,
then replaces the same shell process with the verified CLI. Bind the permit
before exec to the kernel PID/start stamp and a fresh session ID. At callback
time verify the signed direct caller, the exact session, the bounded monotonic
lifetime and the original private permit. Recheck the same permit after a
wait so an expired, deleted or replaced record cannot validate a stale reply.

Observe the real pinned CLI and negative controls: byte-identical copied
settings in another signed CLI with the same session ID, a restart after exit,
a mismatched session on the originally prepared process, expiry, and a permit
replaced while the callback waits. Keep shared user/project settings unchanged.
The separately signed test witness must produce no decision output; every
case without an answer must remain at the native prompt with no tool result.
Do not add an ordinary installer/App route or start the CLI from product code.
Obtain an independent exact-head review before merging.

## Evidence

[The pinned launch report](../../reports/M6-RESPOND-INVOCATION-BINDING.md) records
all seven native attached CLI paths, the unchanged permit and replacement
checks, the shared-config sibling and the executable path quoting control.
The witness has no decision-producing branch.
