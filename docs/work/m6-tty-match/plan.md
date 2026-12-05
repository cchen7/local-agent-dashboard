# M6 I4 — Reject a reused TTY in precise Jump matching

Branch: `fix/m6-tty-match` · SPEC §19, EXP-I6, ISL-50–56.

Use the iTerm2 session evidence already present in the v1 SessionStart
record. Pass the stable GUID (not its positional prefix) to the current
Jump hint. A qualified iTerm2 candidate must have the recorded GUID and
the single exact recorded TTY; a stale, missing, ambiguous or reused
hint falls back to application activation. A bare Apple Terminal TTY
does not qualify for precise matching. Old lifecycle evidence cannot
carry a session GUID to a new start.

Keep the wire format, entitlements and current application-level
delivery unchanged. Do not enable a native driver or contact terminal
applications. Verify the parser boundaries, spool-to-app projection,
same-name reuse and no-enumeration fallbacks. Build the App, run SDM and
the project guards, and obtain independent review of the final SHA.
