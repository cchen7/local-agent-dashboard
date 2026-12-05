# M6: Private launch permits for a scoped Claude invocation

An explicit shell prepared private `--settings` bytes and then replaced
itself with the pinned Claude Code CLI **2.1.337**. The kernel PID and start
stamp recorded before `exec` matched the signed direct caller at its real
permission callback. The permit also required the exact session ID and an
unexpired private record. The test callback did not send a decision.

## Boundary

Preparation uses the [fixed signed client](M6-RESPOND-CLIENT-IDENTITY.md)
and creates a new UUID-named 0600 permit in the anchored private directory.
The permit uses a bounded monotonic deadline. The callback opens the directory
without creating it, validates the actual direct parent's signature and
kernel generation, matches the exact session, and rereads the original permit
after code validation. A later check compares the accepted record's directory
and file identity and bytes, so it does not accept a replacement under the
same name. A missing, changed or expired record supplies no positive proof.
The code is a gate before a potential decision; it does not make validation
and delivery to the CLI one atomic operation.

Only the independently signed developer witness prepared a settings file in
the test root. It generated a fixed `exec` hook command, with the witness's
literal path quoted (including a space and a single quote). The normal App
and installer have no route to create this configuration or act on it. No
shared user/project hook file or real account was involved.

## Actual CLI controls

| Case | What the real callback or native prompt showed |
|---|---|
| Intended launch | Both the PID and creation stamp survived `exec`. Its live signed callback and exact session matched the prepared permit and the same-record recheck. |
| Shared-config sibling | Consumed the same disposable user settings and stayed at its native prompt, without entering the permission callback. |
| Copied settings and same session ID | Another instance of the same signed binary had byte-identical settings and the correct session, but a different kernel process identity, so authorization failed. A separate disposable CLI profile allowed that session ID to open concurrently. |
| Launch after the intended CLI exited | The same settings and session ID in a fresh CLI process still did not authorize it. This was a fresh launch, not a session-resume test. |
| Wrong session on the originally prepared process | The direct caller was the bound process but the session did not match. No authorization. |
| Expired at first callback | The process and session matched; the one-second permit had expired after the guarded startup delay. No authorization. |
| Replacement during a pending callback | The original permit authorized the initial check and unchanged recheck. Substituting identical bytes on another inode in the private directory made the later check fail. |

All seven real CLI runs remained at the native Write prompt without a tool
result or marker. Every test invocation and witness ran with disposable settings
against a fixed loopback provider, not a real account or model. The same-profile
settings bytes remained unchanged after the initial disposable trust/theme setup.
The test verifies this particular launch and these negative cases. It does not
activate an ordinary App or installer route, send approvals, authorize other
clients or establish the production Respond gate.
