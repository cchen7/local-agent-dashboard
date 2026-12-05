# M6 I2 — Measure the packaged non-blocking bridge

Branch: `docs/m6-packaged-latency` · SPEC §19, BR-2/BR-4 and NFR-I3.

Time the unchanged Developer ID bridge through its installed link using a
non-aliased disposable home. Measure all six lifecycle callbacks sequentially
and in a four-worker burst with the offline sandbox already inherited.
Verify silent exit, the exact private records and a complete uninstall.
Exercise malformed, oversized, unregistered, stale registration,
Grok-inherited and no-EOF synthetic calls without touching agent profiles.

Retain all runs and any samples over 50 ms. An instrumented repeat may
separate subprocess launch and exit collection from child CPU; it must
not erase outliers. Distinguish the benchmark from live client timing,
visible App latency and Respond. This work item records the evidence;
it does not alter the App, the helpers or their guards. Obtain independent
review of the tested package and final document head.
