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

This qualifies that app-filtered recording mode on the tested host. It does
not qualify whole-display sharing, every recorder, or every macOS version.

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
