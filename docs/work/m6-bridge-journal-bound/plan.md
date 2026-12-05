# M6 I2 — Bound journal cleanup on the non-blocking bridge

Branch: `fix/m6-bridge-journal-bound` · SPEC §19, BR-2 and NFR-I3.

Publish each lifecycle event and its recovery copy atomically as before,
then perform bounded cleanup of the same session's journal. A backlog can
remain across calls; one callback must not read and parse all of it. Keep
the original 24-hour pruning, the complete recovery snapshot, and v1
encoding. Retain the newest lifecycle boundary, the two tied starts needed
to detect ambiguity, and the newest status. Do not change permission,
installation, terminal, agent or App semantics.

Verify bounded work on a preseeded journal, convergence across subsequent
calls and exact recovery and event projection, including same-time starts.
Compare the original and revised signed packaged helper with matching
seeded backlogs and retain every observed sample over 50 ms. Run SDM,
project checks and an ordinary Release build. Obtain independent review of
the exact final head before merging.
