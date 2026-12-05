# M6 I4 — Constrained Island viewports (ISL-82, ISL-87, NFR-I7)

At 320 × 148 pt, the signed baseline (`34eaf05`, with the same product
source as base `5265c53`) showed a summary for a pending Write or Plan
request without an Open Dashboard action. Monitor and Question already
offered that route. The fix adds it to the Write and Plan fallbacks while
keeping Answer in terminal and Collapse visible. Write does not offer Allow
when its review cannot fit; Plan does not offer its review or approval
choices in the summary view.

## Signed native verification

The signed SyntheticQA artifact from `fada32c` ran on the built-in
1470 × 956 pt display, using the existing software viewport cap and
app-local language and appearance options. Each size was exercised in
English and Simplified Chinese, in dark and light appearances. An isolated
Claude Code CLI 2.1.337 profile used fixed local responses and the app's
packaged helpers. Each run granted its disposable spool through the native
directory picker.

| Viewport cap | Observed in the four language and appearance combinations |
|---|---|
| 320 × 148 pt | Monitor, Write, Plan and Question all showed a single-line summary and an enabled Open Dashboard action in bounds. Request views kept Answer in terminal and Collapse in bounds. Write Allow and Plan choices were unavailable. |
| 420 × 280 pt | Monitor showed two complete cards with its fixed controls. Write showed its review region and file target with Allow available. Plan showed its review region and a Plan source or choices control. Question showed two options and Next. Fixed controls fit without scrolling. |

In the English dark short run, activating Open Dashboard from each of the
three request views left its request pending. Reopening its view allowed
Answer in terminal. All 24 candidate requests returned to the native CLI
prompt unanswered; no approval or tool execution was observed. The probe
read actual native window and control bounds. It did not send keyboard
input, exercise body scrolling or take display snapshots.

## Modeled display geometry

The Swift test covers six geometry cases: 1024 × 640, 1280 × 800,
1512 × 982, 1728 × 1117, 2560 × 1440 at an offset external origin, and a
second external origin with no built-in display in the model. Each case
checks a hidden, left or bottom Dock work area. These 18 combinations check
the width and height caps, 12 pt bottom clearance, top alignment and a
center within 2 pt of the modeled anchor at ordinary panel widths. The deep
bottom reservation is deliberate so the visible-frame bound is exercised.

The cap tests do not change macOS display or Dock settings. Neither these
two native caps nor the geometry tests establish the physical display, Dock,
or lid-closed matrix, including notch alignment on actual 14″ and 16″ Macs.
The earlier Monitor-only results are in [M6-MONITOR-FIT.md](M6-MONITOR-FIT.md).
