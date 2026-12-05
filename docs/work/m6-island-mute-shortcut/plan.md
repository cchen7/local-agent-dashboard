# M6 I4 — Mute from the Island keyboard panel

Branch: `fix/m6-island-mute-shortcut` · SPEC §19.1, ISL-63.

After explicitly opening the Island with its global expand shortcut,
press ⇧⌘M to toggle the existing Island sound preference, just like
the footer button. Leave the panel open. Muting stops an ongoing Island
tone; it does not change the system volume or per-event choices.

Bind the shortcut only while that keyboard-opened panel and its
original foreground app are current. Release it on collapse, app
switch, or an unavailable display. Hover and pointer-only expansion
do not bind it. Keep the existing input rule: no accessibility
grant, keyboard monitoring, input-source change, or injected input
from the product.

Verify the existing footer and new chord toggle the same preference.
In native QA with fixed ABC and owned windows, show the chord works
in keyboard mode, and is delivered to its original target outside
that mode. Run SDM and obtain independent review of the final SHA.
