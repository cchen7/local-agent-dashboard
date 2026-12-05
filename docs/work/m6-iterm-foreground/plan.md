# M6 I4 — Verify iTerm2 handoff from another foreground app

Branch: `docs/m6-iterm-foreground` · SPEC §19, EXP-I6, ISL-52/55.

Use the signed offline iTerm2 fixture and separate signed foreground witness.
While the witness is active, confirm that a missing stable GUID does not
dispatch a selection or change focus. For the valid target, verify the live
tab/split GUID and TTY, the selected window, the untouched other window and
the foreground process after activation. Repeat with at least eleven tabs
and an extra split.

Record the observed need for distinct tab, split, window and foreground
actions. Keep production Automation, denial/revocation, other builds
and pending client validation separate. This report does not change any
runtime, entitlement or settings. Obtain independent review of the
evidence and exact final head.
