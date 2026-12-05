# M6 I4 — Check iTerm2 selection after native tab reordering

Branch: `docs/m6-iterm-reorder` · SPEC §19, EXP-I6.

In the signed two-tab iTerm2 fixture, replace the saved tab ordinal with
an Apple Events selector bound to the exact current-session ID of the
target tab. Verify the selector, move the tabs using the fixture's native
menu, independently read back the swapped order, then dispatch the same
selector and read back the window's current session ID and TTY.

Record which behavior and target build were exercised. Keep TTY reuse,
other reorder scenarios, ordinary-App integration and consent separate.
No runtime or entitlement changes in this evidence PR. Require an
independent review of the final document head.
