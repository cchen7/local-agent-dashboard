# M6 · Measure packaged Claude response latency

Branch: docs/m6-packaged-response-latency · NFR-I2, SPEC §19.3.

Measure signed packaged Write Allow, Send answers and manual plan approval from
a native mouse-down to the pinned Claude Code 2.1.337 process delivering the
matching tool result to a fixed local provider. The App and its packaged
installer and callback are pinned to the current main tree. Use one outstanding
request at a time, disposable profiles and the native folder grant.

Run a pilot for each path, then 20 attempted samples per path. Report sample
counts, failures, median, nearest-rank p95 and maximum. Cross-check both
endpoints on the same monotonic clock. Do not select only fast successful
attempts or include the pilots in the final series. Before each decision,
verify no response, marker or tool result. Check the exact result afterward.
For the plan, verify a subsequent separate native Write prompt without writing.
The question fixture uses click-only chosen options; draft entry is not timed.

Publish only the sanitized evidence and capability boundaries. The test does
not qualify real providers, concurrent queue latency, other versions or
distribution. Follow SDM and obtain independent review of the final commit
before merge.
