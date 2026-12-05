# M6 I4 — Capture qualification and accurate sharing controls

Branch: `docs/m6-capture-qualification` · SEC-9, ISL-6

Keep the existing default sharing setting and make its scope clear in Island
Settings in English and Simplified Chinese. Tell the user how to hide the
Island when sharing the entire display. No new system permission, capture
monitor, or recording capability in the product.

Record real native video from the signed SyntheticQA app in all three
settings states (default, opt-in and restored). Restrict the recorder to the
known synthetic process and crop, with no audio, and keep the clips local.
Require the synthetic Dashboard to appear and the opt-in Island to be visible
as controls. State which ScreenCaptureKit mode was tested and which modes,
including whole-display sharing, are not qualified by it.

Independently review the exact head; do not extend a scoped recording result
into universal capture protection.
