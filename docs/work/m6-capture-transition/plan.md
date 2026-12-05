# M6 I4 — Check capture exclusion while the Island recreates its panel

Branch: `docs/m6-capture-transition` · SPEC §19, ISL-6.

Qualify the current signed SyntheticQA runtime during the native panel
replacements introduced for full-screen window eligibility. Use a
whole-display ScreenCaptureKit source with a fixed, guarded crop over
an opaque test-only foreground on the existing external display. Count
complete frames throughout repeated real hover expansions and pointer exits.

Require only the fixture background when sharing is initially off and when
it is restored off. Explicitly enabling sharing is the positive control:
the same recreated Island body must appear in complete captured frames.
Verify the native window identities change rather than only sampling
a steady panel. Do not retain video, frames or audio, request permissions,
or modify product behavior. Record the specific recorder, host, crop and
limits; obtain independent review of the final document head.
