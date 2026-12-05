# M6 I2 — Connect live sessions and jump to their apps

Branch: `feature/m6-island-connected` · FR-001, ISL-50–51, ISL-72–74, BR-1, IN-1

Keep the no-hooks Monitor available. The user can install the verified non-blocking
personal hooks, explicitly choose the private spool in Island Settings, see
current Connected sessions and Installer status, then jump to a known app.
Unmatched hook sessions are labelled live and not indexed. Unknown or invalid
terminal, grant or client evidence must leave the relevant action unavailable
or use the indexed Dashboard. No blocking hook, tool decision, new entitlement,
network call, editing of agent config by the app, or precise tab selection.

- Check the signed, sandboxed distribution layout, both self-contained helpers,
  Hardened Runtime and matching Developer ID Team. Verify scoped installer plan,
  idempotence, preservation of adjacent edits, and byte-for-byte uninstall on
  disposable profiles. Verify that only the opt-in installer writes configs.
- In the signed app, exercise explicit spool selection, snapshot and live
  delivery, reconnect, removal and replacement, privacy exclusions, invalid
  files and same-session start/end reordering. Verify that Jump cannot use
  missing, stale or ambiguous evidence or activate a replacement instance.
- Measure NFR-I1 event to visible UI and NFR-I3 non-blocking helper exit
  independently. Record keyboard and actual terminal coverage separately.
  Preserve the Observe turn boundaries and compact layout from I1.
- Reconcile with the actual merged I1 tree, verify the final combined candidate
  and request independent review of the exact PR head before merge.

The independent review requires regression evidence for revoked and reinstalled
registrations, competing readers with an expired heartbeat, moved bundles on
uninstall, replacement terminal instances, and index privacy denials overriding
older hook hints.
