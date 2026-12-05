# M6 I2 — Verify the signed package's Connected installer lifecycle

Branch: `docs/m6-packaged-connected` · SPEC §19.2, BR-1.

Use the Developer ID arm64 Release package built from current main. Compare
the extracted App and helper signatures, team, hardened runtime, secure
timestamps and helper digests with the exact archived bytes.

Exercise the unmodified packaged CLI helpers in a newly made private home
with no symlinked ancestors and no network or access to personal agent
files. Verify dry-run and declined confirmation, install both synthetic
profiles, exact no-op on reinstall, all six lifecycle notifications, and
byte-for-byte restoration on uninstall while preserving unrelated fixtures.
Contrast the same installer against a symlinked home spelling.

Record the measured scope and limitations in the Connected report. Do not
change App, helpers or entitlements, install anything in actual profiles,
run the ordinary App, notarize or publish a release. Run SDM and get
independent review of the final document head.
