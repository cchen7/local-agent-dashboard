# M6 I4 — Capture qualification

The Island requests exclusion from window sharing by default. This is not a
guarantee for whole-display sharing or third-party recorders.
[Apple's AppKit documentation](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none)
describes the limitation of the legacy sharing value. Before sharing an entire
display, turn off **Show Dynamic Island** if the Island must remain hidden.
The App does not monitor capture or request Screen Recording permission.

## What was recorded

On macOS 27.2.1, a ScreenCaptureKit recorder included only a signed SyntheticQA
process. The silent video was cropped to include both its Island and its
synthetic Dashboard. The Dashboard remained visible in all three trials:

| Island sharing state | Island in the scoped recording |
|---|---|
| Off by default | Absent |
| Manually enabled (positive control) | Visible |
| Switched off again | Absent |

This video qualifies the app-filtered recording mode on the tested host.

## Whole-display source comparison

On macOS 27.2.1, the signed SyntheticQA artifact from `6db3016` (the same
source tree as merged `7488914`) was also sampled with a ScreenCaptureKit
display filter with no excluded windows and no application filter. The
stream was cropped to a 220×128 pt area below the menu bar on a 1920×1080 pt
external display. The area contained only the test Island and a known
opaque fullscreen test background. The background remained visible beside
the Island in every accepted frame.

| Island sharing state | Complete frames | Frames showing the Island |
|---|---:|---:|
| Off by default | 17 | 0 |
| Manually enabled (positive control) | 17 | 17 |
| Switched off again | 17 | 0 |

This was a live, whole-display-source stream with a safety crop. Only
aggregate counts were retained; no frames or audio were saved. The test
used existing capture access and did not request permissions. It verifies
that configuration on the tested host and says nothing about other
recorders, meeting apps or macOS versions. The guidance to turn off
**Show Dynamic Island** for sensitive whole-display shares still applies.

## Capture across native panel replacement

The signed SyntheticQA runtime `9cb71fb` matched the runtime and build inputs
of `main@c868e37`. On macOS 27.2.1, the setting to hide collapsed full-screen
activity was enabled so ordinary-display hover expansion and pointer exit
recreated the native Island window. Each trial observed three collapsed
windows and two expanded windows with distinct window identities.

A continuous ScreenCaptureKit display-source stream with no excluded
windows sampled the expanded body below the menu bar, in a fixed 220×128 pt
crop over an opaque synthetic foreground window in an ordinary Space.
An out-of-sample fixture marker kept complete frames flowing. The sampler
checked the crop's window ownership and fixture color before classifying
each complete frame. It compared the body region with an adjacent control
of the same synthetic background color, allowing a three-level difference
per RGB channel.

| Island sharing state | Complete frames | Body differed from the control | Body visibly present | Sampled during window movement |
|---|---:|---:|---:|---:|
| Off by default | 107 | 0 | 0 | 12 |
| Manually enabled | 105 | 55 | 47 | 11 |
| Restored off | 106 | 0 | 0 | 14 |

No background control failed. The allowed trial confirmed 47 frames
with a recognizable body; the color comparison was more sensitive than
the body classification. The off trials found no difference in the
measured body region. Only aggregate counts were kept. This does not
cover the ears above the crop, frames not sampled, other recorders, or
general whole-display or meeting-app sharing.

## Reproduce the comparison

1. Start the signed SyntheticQA candidate with a disposable presentation
   identity and invented showcase sessions. Keep the Island visible on the
   same physical display in all three trials.
2. Use ScreenCaptureKit's display filter that includes just this QA process,
   not a filter that specifies only the Dashboard window. Crop to the Island
   and a positive-control region inside the Dashboard. Record video with
   audio and the microphone off.
3. Keep the same crop for off by default, on, then off again. Require the
   Dashboard in all three recordings and require the Island in the on trial.
   Keep recordings and local evidence receipts out of the public repository.

For the whole-display-source comparison, first cover a dedicated test
display with an opaque synthetic fullscreen window. Use a display filter
with no window exclusions and limit its source rectangle below the menu
bar to the verified Island and test background. Before starting and before
processing a frame, verify the test foreground, display, window identities
and that no unrelated surface can intersect the crop above its background.
Count only complete frames with a positive background control. Require
visible Island samples in the on trial and retain only aggregate results.
