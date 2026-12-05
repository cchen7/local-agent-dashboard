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

This qualifies native selection and readback inside the tested iTerm2
fixture. It does not qualify the ordinary App, foreground handoff,
TTY reuse, or denied and revoked consent. With the
restoration server enabled, the isolated launch did not advance to a
testable session. Keep application-level activation as the product
behavior until the remaining signed-App gates pass.

Apple Terminal's separate sandboxed fixture exposed a window ID and 11
tab controls but did not expose a usable terminal TTY. It is not
qualified by the iTerm2 result.
