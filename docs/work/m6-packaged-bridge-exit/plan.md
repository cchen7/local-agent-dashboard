# M6 · Recheck packaged non-blocking bridge exits

Branch: docs/m6-packaged-bridge-exit · NFR-I3, BR-1–2 and BR-4, SPEC §19.3.

Repeat the exact lifecycle workload using the current notarized ordinary
App's unchanged packaged helpers. Use the original Developer ID BR-2
artifact as a comparison rather than attributing anything to elapsed
time or a clean rerun. Use three fresh offline disposable homes per
artifact, alternating package order across pairs. Each run has 384
serial and 192 four-worker start, prompt and end callbacks across
Claude and Copilot. Do not mix the negative controls into that series.

Check every resulting private record, the original installed symlink,
and uninstallation restoring the synthetic configuration. Record the
parent monotonic phases (spawn, input, reap, collect) and per-child CPU,
faults and context switches. Preserve every outlier and failed attempt.
If a measured overrun returns, report what the phase data can identify;
do not infer the two older causes from a clean repeat.

The workload has no App reader or hosted client. Compare with the
50 ms observed bound without making an unconditional wall-time claim,
or closing any other M6 gate. Change public evidence documentation
only and get independent review of the exact final commit.
