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
