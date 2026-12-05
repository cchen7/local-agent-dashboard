# M6 I4 — Document the whole-display capture check

Branch: `docs/m6-display-capture` · SPEC §19.3, ISL-6 / EXP-I4.

Record a restricted crop from a ScreenCaptureKit whole-display source that
contains only an owned fullscreen fixture and the test Island. Verify the
same footprint and source with sharing off, on, then off again. Require the
fixture background as a control and the Island with sharing on. Abort on a
change in ownership, foreground or capture permission. Keep only aggregate
counts, without recording audio or retaining images.

Use the signed SyntheticQA artifact with the current main tree. Preserve
the previous app-filtered video result and the warning for untested
recorders and sharing modes. Change only the capture report and work plan.
Run SDM and obtain independent review of the exact candidate before merge.
