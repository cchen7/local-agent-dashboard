# M6 · Play a pending request's sound once

Branch: fix/m6-approval-tone-once · ISL-20–25, NFR-I6, SPEC §19.

The current panel remembers only its immediately previous queue head.
When an earlier request is published after a later request was already
displayed, resolving the earlier request can present the later request
again and replay its arrival sound.

Remember sound eligibility by the verified request ID until expiry. Keep the
history local to the panel, bounded, and independent of presentation/approval
state. Returning to a head must still show that request. A new request may
play its sound; passive refresh, collapse/reopen or resurfacing must not
play the same arrival twice. Respect mute, expiry, and display availability.

Use a focused sequence that exercises an older request entering after the
later one was presented. Prove the later request remains pending and reappears
without a second playback; also check a new request and existing queue
fallback. Run focused/package tests, a signed isolated App check and
independent review of the final head. No provider, registration, permission,
notification, opt-in or decision transport changes.
