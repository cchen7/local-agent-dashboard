# M6 I4 — Native iTerm2 tab and split qualification (EXP-I6)

The official Developer ID iTerm2 3.7.9 arm64 build ran from a scratch
directory on macOS 27.2.1. It was never moved to Applications or used with
a personal profile. The launch disabled the session-restoration server
for this disposable process using the 3.7.9 setting `RunJobsInServers`.
The fixture blocked IP egress and ordinary profile access.

A separate signed, sandboxed QA host had an Apple Events exception only
for iTerm2. It checked the fixture's bundle path, PID, kernel start time
and code hash before sending events. It used the existing nonprompting
test-host path; there was no new consent prompt. The host opened only
inert test sessions and read only window and session identity, never
shell text, contents or history.

| Case | Native observation |
|---|---|
| Inventory | One test window had 11 tabs and an additional split. All 12 sessions returned distinct TTYs and stable session IDs. |
| Different tab | Selecting a returned tab object made the expected session ID and TTY current in the window. Selecting a session alone did not establish the cross-tab result in this fixture. |
| Same tab, different splits | Selecting each of two distinct sessions in one tab made its stable ID and TTY current in turn. |
| Removed session | After a fixture session closed, its old ID remained invalid after opening another tab. The replacement did not reuse the TTY in this run; no selection was dispatched to the stale ID. |

## Native tab reorder

A separate two-tab fixture used a tab selector whose current session had
the exact target ID, rather than saving a tab ordinal. The QA host read
back the matching ID and TTY before moving the tabs. The native **Move Tab
Left** action then swapped their positions. The test read both positions
back to verify that the swap really happened.

Dispatching the same session-ID selector after the move made the original
target ID and TTY current in the window. No ordinal was used for that
selection. This is one actual reorder on the same isolated iTerm2 build
and does not qualify every reorder, cross-window move or disappearance.

## Native TTY reuse

A separate signed metadata probe kept the ordinary App's frozen sandbox
entitlements. It could `lstat` a disposable, owned PTY without opening
the endpoint, while a known synthetic file outside the sandbox remained
unreadable. Eight controlled reallocations reused the PTY name and
device number; all eight had different inodes. The creation timestamp
alone did not distinguish those pairs.

In another isolated iTerm2 run, the signed host closed an inert test
session and waited for its original PTY to be released or replaced.
After opening two replacement tabs, one had reused the old TTY name
with a different device fingerprint and native session ID. Reading the
old ID still failed; the host did not send selection to it.

This demonstrates one native reuse case and the metadata available to
the sandbox. It does not show that a metadata check alone makes an
Apple Events selection atomic, or that every TTY is distinguishable
under every reuse sequence.

## Native handoff from another foreground app

The same iTerm2 build was tested with an independent, signed origin
window in the foreground. The origin window had no Automation
entitlement; the sender was the same dedicated sandboxed QA identity,
running separately with its existing nonprompting access. The sender
verified that the origin was still foreground immediately before
selection. An unknown session GUID produced no match and left the
origin and iTerm2's current window unchanged.

A two-window control passed, then a second run used 11 tabs plus a split
in one window and an additional session in the other. The 13 sessions had
distinct TTYs and GUIDs. The host selected the intended background tab
using its current session's stable ID, then confirmed and selected the
other split by its own GUID and TTY. Tab and split selection did not
raise that window. Selecting the window by its native ID made it current
in iTerm2, and an explicit activation of the verified iTerm2 process made
it foreground. The final readback confirmed the foreground PID, window
ID and requested split's GUID and TTY. The second window's current
session was unchanged.

This qualifies a native handoff from a separate app in the isolated
fixture, not the ordinary App or denial and revocation of its consent.
It does not prove atomicity between tab, split, window and activation
operations. With the restoration server enabled, the isolated launch
did not advance to a testable session. Keep application-level activation
as the product behavior until the remaining signed-App gates pass.

Apple Terminal's separate sandboxed fixture exposed a window ID and 11
tab controls. A second fixture used the native **New Command** dialog
to request an inert executable without a shell. The subsequent read of
the front window still did not return a usable TTY, and the fixture did
not confirm that the executable started. Apple Terminal is not
qualified by the iTerm2 result.
