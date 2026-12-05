# M6 I3 — Show the real private request queue with the Monitor running

Branch: `feature/m6-live-qualification-queue` · ISL-11–12, ISL-20–25, ISL-80–83, NFR-I6, SPEC §19.
Base: merged signed decisions and response timing evidence.

Project the real pending Write, Question and Plan fixtures into the existing
ordered, bounded request summaries. Show the total across all three kinds,
with the oldest detail and only that request's decision controls. Waiting
rows are read-only. Collapse leaves the native clients unanswered and must
leave a discoverable pending badge even when the Monitor is idle. Preserve
compact folding, the oldest request's epoch, and pinned actions.

Verify one signed SyntheticQA App with the authorized directory, thirty
representative running Connected sessions, and ten concurrent pinned native
CLI test sessions using the same private spool. Prove order, count, actual
waiting rows, collapse/reopen, the next request and no accidental answers.
Independently verify idle pending rediscovery, and do not infer production
readiness. Use the fixed disposable fixtures only. Do not alter ordinary
App registration, the SDK/network or permissions. Merge only the independently
reviewed exact head after the documented checks and signed runtime test.

## Test design

Use the existing synthetic Connected lifecycle records for Monitor activity,
and independently pinned CLI `PermissionRequest` callbacks for the waiting
side. Compare the displayed order to the live request IDs and keep pending
clients unanswered across collapse, individual actions and scope release.
The idle test has no Monitor events and constrains just the test viewport.
