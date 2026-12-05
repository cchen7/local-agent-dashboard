# M6 I2 — Verify packaged bridge storage failures and recovery

Branch: `docs/m6-bridge-storage-failure` · SPEC §19.2–3, BR-1/BR-2 and NFR-I3.

Use the reviewed combined main source and an ordinary Developer ID App-only
ZIP. In a bounded disposable disk image, confirm a real ENOSPC for the
fixture file system and exercise a valid non-blocking callback through the
installed helper link. Recover space and repeat the same callback. Temporarily
move the fixture spool out of place and verify that it is not recreated
before restoring it and repeating the callback. Require silent exit, exact
queue/journal outcomes, successful restoration and exact uninstall.

Report the results and limits separately from real agents, blocking failure
semantics, notarization and clean-account launch. Do not change runtime code,
permissions or any ordinary profile. Obtain independent review of the final
document head and original evidence before merging.
