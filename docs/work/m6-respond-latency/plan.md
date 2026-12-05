# M6 I3 — Measure physical click to confirmed CLI response

Branch: `docs/m6-respond-latency` · NFR-I2, EXP-I1/I2, SPEC §19.3.

Use the sealed, reviewed #98 SyntheticQA executable and helper with the pinned
CLI and fixed disposable provider. Measure from the guarded physical mouse-down
that begins an explicit decision to observation of the matching tool result
at the fixed local provider. Include provider transport and parsing so this is
an upper-bound observation of CLI unblocking for the measured lane. Check that
the two test processes share the same monotonic timebase. Preserve trial
counts, p50, nearest-rank p95, max, failures and the exact fixed response.

Measure the affirmative Write, three-step question and manual plan approval
paths separately on the same host. Before the click, require the matching live
request and zero tool results/markers. After manual plan approval, also verify
the separate Write prompt and no edit. Keep the executable, helper, ordinary
App, real provider and production Respond unchanged. The production NFR-I2
gate cannot be closed from fixture samples alone. Receive an independent
verdict on the exact candidate before integration.

## Evidence

[The signed fixture report](../../reports/M6-RESPOND-LATENCY.md) records all
60 planned main-series trials, per-path p50/p95/maximum, the separate pilot,
clock calibration, exact response checks and the remaining production gap.
