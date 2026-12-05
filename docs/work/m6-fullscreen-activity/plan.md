# M6 I4 — Keep passive Island activity out of native full screen

Branch: `feature/m6-fullscreen-activity` · SPEC §19.3, ISL-86.

## Goal and scope

Offer a per-display full-screen presentation setting in Island Settings.
When enabled, collapsed working and result banners stay out of any native
full-screen Space, while remaining visible in ordinary Spaces on other
selected displays. An explicitly opened Monitor remains available. Leave
the setting off when absent from saved preferences. Apply the system's own
window collection behavior, without inferring full screen from frontmost
applications or screen-sized windows.

## Acceptance and verification

- With the option off, retain the present behavior. With it on, verify a
  normal window covering the external screen does not hide the Island.
- With all displays selected, verify native full screen suppresses passive
  windows exactly on the affected display, including when another display
  has focus. Confirm manual expansion and collapse, exit from native full
  screen, persistence after reopen and no change to the client's focus.
- Verify English and Simplified Chinese settings strings, build and run the
  signed SyntheticQA app in the existing display configuration, run SDM and
  project guardrails, and get independent review of the final SHA.

No new permission, display preference change, response route, hook, or
notification. Respond and the rest of the physical display matrix remain
separate acceptance items.
