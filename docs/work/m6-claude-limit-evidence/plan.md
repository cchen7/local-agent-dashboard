# M6 I0 — Record the bounded Claude limit sample

Branch: `docs/m6-claude-limit-evidence` · EXP-I7.

Check a bounded sample of regular primary Claude Code project transcripts and
the local `stats-cache.json` for persisted limit metadata. Check known
structured fields only. Keep aggregate counts and schema names; do not retain
source text or values, read authentication files, invoke the model, call a
usage API, or change Claude settings. Verify the sampler with synthetic
records, including nested lookalike content and linked files.

Record the observed scope and the limits of version attribution in the M6
capability notes. Distinguish documented live metadata from a qualified
on-disk sample. Do not change the App, supported readouts, or source ingest.
Run SDM and obtain independent review of the exact candidate before merge.
