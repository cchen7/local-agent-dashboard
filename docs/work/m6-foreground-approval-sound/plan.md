# M6 · Respect the foreground terminal mute setting for approvals

Branch: fix/m6-foreground-approval-sound · ISL-20–25, ISL-60–65, SPEC §19.

The approval panel plays its arrival sound through a different path from
turn sounds. Verify whether an approval still sounds while its own terminal
is frontmost. Apply the existing mute preference only when a verified active
session start binds that approval's live CLI generation to the exact
frontmost terminal process. Without this evidence, an audible alert is
preferable to suppressing the wrong session's alert.

Keep the queue, panel, deadlines, decision and jump transport unchanged.
Respect an explicit opt-out. Consume the one sound opportunity even when
muted, so focus changes or a return to the head do not replay it. Use the
signed isolated App, packaged helpers, fixed local CLI fixtures and owned
native terminal processes for the verification. Prove a matching foreground
case and distinguish no match, another foreground app and opt-out; do not
send a decision in these cases. No new permissions or external services.

Run SDM, signed SyntheticQA and Release checks, then obtain independent
review of the exact final commit before merge.
