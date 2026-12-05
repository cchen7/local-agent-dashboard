# M6 I4 — Check native TTY name reuse and stale session identity

Branch: `docs/m6-pty-identity` · SPEC §19, EXP-I6.

First check whether a signed QA app with the ordinary App's frozen
entitlements can read metadata of an owned disposable PTY without
opening the endpoint. Compare its initial and reallocated identities
while a separate synthetic file proves the sandbox boundary.

Then close a real inert iTerm2 fixture session, wait for the PTY to be
available, and verify whether a new signed-app fixture tab reuses the
name with a different native session ID and device fingerprint. Confirm
that the old reference is rejected without sending a selection. Retain
the separate Apple Terminal fixture result. Do not change product code,
entitlements or ordinary terminal files. Perform independent review of
the final evidence commit.
