# M6 I3 — Respond to the verified plan in the signed test app

Branch: `feature/m6-plan-qualification` · EXP-I1/I2, ISL-40–41, BR-3, SPEC §19.
Base: merged native plan wire and signed question qualification.

Present the fixed disposable plan in the real signed SyntheticQA panel. Offer
exactly the choices verified for this CLI: approve with Auto mode, approve and
review each edit, or keep planning with explicit feedback. Neither arrival,
collapse, Return in the editor nor dismissing the review may approve the plan.
In manual mode the next Write still needs its separate native confirmation.

Use a distinct mailbox request type, with a known session and plan file beneath
the test root. Bind decisions to the current visible presentation and reader;
wrong type, version, mode, old request, missing lease and expiry must release
without approval. Limit feedback in this qualification to the fixed test text.
Verify against the signed folder-picker path and same pinned CLI/provider
fixture used by the native comparison. Exercise all three choices, an
unanswered draft and release/disconnect.

Keep ordinary App and installer registration, other clients, real service and
production Respond out of scope. Preserve the signed entitlement set, native
preview and existing approval/question paths. Independent exact-head review
and complete checks gate merge.

## Implementation boundary

The read and decision checks have separate gates. The visible review verifies
its presented request and plan fit; the helper verifies the private lease and
the exact original plan file before returning either decision. Auto and manual
are encoded as explicit session modes; no mode is assumed on approval. The
feedback editor shares the question editor's native focus mechanism but has no
Return-to-send action. Send is separate from selecting or editing a choice.
