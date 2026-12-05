# M6 · Measure packaged Connected event-to-visible latency

Branch: chore/m6-packaged-visible-latency · NFR-I1, SPEC §19.3.

Qualify the current signed App's native Connected display against the actual
packaged lifecycle helpers. Use a disposable no-network home and profiles;
verify the installer and exact executable before invoking the installed link.
Measure a synthetically supplied prompt callback from the parent timestamp
before launching the helper to observing its exact visible card in the
owned App's Monitor. Keep 29 background sessions and verify the 30-running
count after the prompt and the return to 29 after the end event.

Plan 32 measured samples per supported lifecycle lane after a separate
warmup. Confirm the matching journal entry, no stray/duplicate lifecycle
records, the monotonic clock bracket, and normal teardown. Report starts,
misses, nearest-rank p95 and maximum for event-to-visible separately from
the measured helper exits. Report any observed exit above 50 ms without
overriding the prior NFR-I3 outliers.

The run does not qualify hosted agents, approval delivery, burst timing,
clean-account launch or the display matrix. Publish sanitized results and
obtain independent review of the exact change before merge.

The preflight reproduced Foundation returning a /tmp alias for a home under
/private/tmp. The packaged helper correctly rejects that alias. Add an
explicit option in SyntheticQA only for a fixed UUID-named private fixture
under /Users/Shared. Preserve the default fixture location and the ordinary
Release path. The alternate location still requires the exact spool and a
native directory grant. Use this canonical location for the unchanged
Developer ID packaged helpers.
