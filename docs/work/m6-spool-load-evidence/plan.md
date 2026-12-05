# M6 I2 — Record the loaded spool latency checks

Branch: `docs/m6-spool-load-evidence` · SPEC §19.3, NFR-I1/I3.

Use the signed SyntheticQA build matching the current main runtime and
the production bridge command compiled with a QA-only home binding.
Keep the process, spool, app profile and sessions isolated. Observe the
native Monitor as a measured prompt raises the running count from 29 to
30. Separately time the isolated bridge on all three supported lifecycle
events without a per-event test sandbox launcher. Retain the timing
aggregates without agent or session content.

Update the Connected evidence report, including both measurement
boundaries and what remains untested. No runtime, installer, permission
or dependency changes. Run SDM and obtain independent review of the
exact documentation candidate before merge.
