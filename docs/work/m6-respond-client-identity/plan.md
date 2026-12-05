# M6 I3 — Verify the live client before binding a scoped Respond invocation

Branch: `feature/m6-respond-client-identity` · EXP-I1/I2/I5, SEC-9, SPEC §19.
Base: merged signed decisions, scoped registration and mixed queue evidence.

Build the identity check that the future single-invocation entry can reuse.
Verify the signed executable before preparing launch settings and recheck
actual running code at the CLI callback, using the kernel PID and start stamp.
Match the exact qualified version's code directory hash and vendor identity.
Do not treat a filename, environment variable, hook payload or PID alone as
client evidence. Do not fetch a certificate or model over the network.

Exercise the real pinned CLI through private `--settings`, with the observed
callback process shape and a harmless no-decision request. Also test a non-opted
sibling, an unsigned or unrelated caller and an invalid process generation.
Observe the native prompt and absence of execution when there is no answer.
Keep the endpoint unregistered in the ordinary App/installer: the identity
check does not grant consent or establish a production enrollment. Preserve
exact failure and timing evidence and obtain independent final-head review.

## Evidence

[The pinned caller report](../../reports/M6-RESPOND-CLIENT-IDENTITY.md) records
the actual `exec` callback, same-profile sibling, shell/non-CLI negatives and
stale start stamp. The SDK validation is offline; the signature and the sole
no-decision hook witness do not create an enrollment or a response.
