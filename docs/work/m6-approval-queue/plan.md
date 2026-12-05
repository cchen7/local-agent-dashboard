# M6 I3 — Pending approval queue presentation

Branch: `feature/m6-approval-queue` · SPEC §19, ISL-23, ISL-81/82, NFR-I6.

Show a bounded read-only projection of normalized approval requests: oldest
first, a fixed position/count, and waiting rows after the current detail.
Show an ear count instead of the waiting rows when the viewport is too short.
Keep the current title and footer in view. Use a ten-request opt-in
SyntheticQA fixture with independent order and layout assertions.

Use the existing native approval details and masking policy. This slice does
not consume a real agent's requests, write a decision, start a hook, or add
permissions. Actual Respond still requires the exact client gates in SPEC.
Ordinary Release must not contain the opt-in fixture. Obtain independent
review of the final SHA before merging.
