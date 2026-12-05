# M6 I4 — Dismiss the Island on outside click

Branch: `fix/m6-island-outside-click` · SPEC §19.3, ISL-84

When the Island is expanded, an outside mouse down closes it even if the
pointer was already outside or the frontmost application does not change.
The click still reaches the original window. Clicking inside the Island
continues to operate its controls. An outside click dismisses presentation
only; it does not select or answer anything.

Observe mouse-down delivery only while an expanded window is present. Do
not capture keyboard events, record click details, request a permission,
or change the banner timer or the existing hover/shortcut behavior.
Full-screen presentation settings and Respond are separate gates.

Verify the pinned signed SyntheticQA build with real mouse events inside
and outside the Island. Exercise both an owned Dashboard window and a
separately scoped test window that stays frontmost. Confirm that the
original click still operates its destination, and that reopening works.
Run SDM and the product guardrails; obtain independent review of the
exact PR head.
