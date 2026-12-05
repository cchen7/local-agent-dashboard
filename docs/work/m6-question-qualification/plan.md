# M6 I3 — Send an explicit question answer from the signed qualification panel

Branch: `feature/m6-question-qualification` · EXP-I1/I2, ISL-30–31, SPEC §19.
Base: merged plan and question wire reports.

First prove the pinned CLI's native answer encoding for a multi-step fixture
with a multi-selection and an Other answer. Compare the attached native PTY
result to the invocation-scoped decision, and require no tool result before
final submission. Keep the question content fixed and synthetic on this lane.

Then use the signed SyntheticQA panel and the real selected-folder bookmark
for that fixture. Reuse the native draft controls; selecting, preparing,
closing and re-opening never submit. Only an explicit Send for the currently
visible request can submit. Map stable question/option positions back to the
pinned CLI input in the test helper. The mailbox must reject a mismatched
question, wrong decision kind and any invalid or stale selection, and release
back to the terminal on disconnect, expiry or App exit. Verify final result
against the native CLI transcript and verify the unanswered controls with the
same signed App. Keep ordinary App, shared settings, real providers, plan
approval and production Respond out of this slice. Independent exact-head
review and full project guards before merge.

## Checkpoint: real combined CLI answers

An attached native PTY presented three questions. The fixture chose Detailed
format, both section options, then typed a fixed Other answer. The final
review page stayed unanswered for 2.073 s with no tool result. After explicit
Submit, the CLI produced the same local `tool_result` and provider receipt as
an explicit invocation-scoped hook answer. The tested multi-select string was
`Local checks, Review notes`; the single/Other fields preserved exact answers.
A separate empty hook stayed at the native questionnaire with no result for
2.023 s. This fixes the expected fixture mapping; it does not qualify sending
from the signed App yet.

## Signed test design

The question request uses a distinct mailbox version from the existing Write
fixture. Send is separate from preparing the review and is bound to the exact
visible presentation and draft. Keep the fixture hook opt-in through the CLI
invocation; preserve the ordinary executable refusal and frozen entitlements.
