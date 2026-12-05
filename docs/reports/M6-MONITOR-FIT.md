# M6 I4 — Constrained Monitor fit (ISL-81 through ISL-84)

The Monitor switches to compact cards on displays shorter than 760 points,
or when the room below the ears cannot show three full cards along with the
fixed controls. A compact card puts its title and current activity inside the
same row, falling back to the last prompt when no tool is active. Status dots
remain labeled for accessibility.

If two or more sessions are available but fewer than two complete cards fit,
the Monitor shows a single-line session count and keeps its fixed controls.
A lone session can still show its complete card. Narrow or height-constrained
views hide the inline keyboard hint; the Close control keeps its help.

## Signed native verification

On macOS 27.2.1, the signed SyntheticQA build `9cb71fb` used the real Island
and its indexed synthetic sessions. Two measurements imposed a viewport cap in
the test build only, without modifying macOS display settings.

| Monitor viewport | Result |
|---|---|
| 360 × 175 pt, English / dark | The pre-fix control showed one complete card, no summary, and the inline hotkey hint. The fix showed the count, hid the inline hint and kept all five checked controls in bounds. |
| 380 × 216 pt, Simplified Chinese / light | Two 44 pt cards fully in view, localized Dashboard action and the existing prompt fallback. No inline hotkey hint. |
| 660 × 324 pt, English / light, no cap | Three full cards, fixed controls and the inline hotkey hint. |

A separate live synthetic log established a current Bash action. The capped
Monitor kept its sole 44 pt card, retained the indexed command and exposed the
Running status to accessibility. This test replayed log records only; it did
not execute the command. The real shortcut opened each measured panel without
moving focus away from the verified SyntheticQA instance.

Model tests cover the compact threshold and one-/two-card boundaries. The
ordinary Release binary does not contain the SyntheticQA viewport cap. The
capped measurements qualify Monitor rendering and responsive layout, not the
remaining physical display/Dock/lid combinations or Respond views.
