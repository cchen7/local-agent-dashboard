# M6 · Verify working-indicator cadence on the built-in display

Branch: docs/m6-builtin-cadence · NFR-I5, ISL-1–6, SPEC §19.3.

Measure the current signed SyntheticQA working indicator on the physical
built-in display. Run three captures per ear layout (Standard and Compact),
alternating order. Exclude pilots from those runs. Scope ScreenCaptureKit
to only the verified QA process and a crop strictly within the left ear.
Confirm built-in refresh, notch geometry, unchanged window and existing
recording access; never request new permission. Save only timestamps,
counts and geometry, no frames or audio. Do not change global display,
Dock, capture or Reduce Motion settings.

Record effective changes in complete frames against the host refresh rate.
Measure a separate native pointer click for each ear size; begin outside
the panel and verify expansion before the hover delay while the owned
Dashboard remains key. Do not send desktop keys or use personal sessions.

Report misses without substituting a narrower crop or excluding slow
samples. Results apply only to the tested physical display. Follow SDM
and record an independent review of the exact change before merge.
