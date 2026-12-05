# M6 I4 — Passive Island activity in native full screen (ISL-86)

In Settings → Island, turn on **Hide collapsed Island in full screen**.
On a display showing ordinary desktop windows, the Island still behaves
normally. On a display showing another app in native full screen, the
collapsed Island stays out of that Space. The existing Control–Option–Space
shortcut can still open the Monitor when enabled. The setting is off by
default and persists when changed.

## What established the window behavior

The frontmost app's presentation flags turn off when focus moves to an
ordinary window on the other display, even while the first display remains
in native full screen. A borderless ordinary window can also have the exact
same bounds as a native full-screen window. Neither signal is used.

An accessory probe hid its `fullScreenNone` window in native full screen,
but the same flag did not hide the regular app's window. On the regular app,
creating a fresh `fullScreenPrimary` panel kept it out of another app's
full-screen Space; creating an auxiliary panel let it join. [AppKit documents
this opt-out](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/canjoinallapplications).
The Island switches panel types only when its required window behavior
changes. A replaced window cannot leave behind a queued hover action.

## Signed native acceptance

On macOS 27.2.1 with separate Spaces, the signed SyntheticQA build
`388d4c5` ran on a 1470×956 pt built-in display and a 1920×1080 pt
external display. The harness entered and exited native full screen only
in disposable AppKit windows. It observed only the test windows and kept
the system display and permissions settings intact.

| Case | Built-in / external Island |
|---|---|
| Off; external native full screen | Collapsed / collapsed |
| On; external native full screen, foreground on either display | Collapsed / hidden |
| Shortcut open, then close, while external full screen remains active | Collapsed / expanded, then collapsed / hidden |
| On; both displays in their own native full-screen Spaces | Hidden / hidden |
| Leave external full screen, then built-in full screen | Hidden / collapsed, then collapsed / collapsed |
| On; ordinary borderless window covering the external screen | Collapsed / collapsed |

Over the ordinary external window, a physical hover opened the Monitor and
leaving it collapsed it without moving focus. The shortcut kept the verified
synthetic app in the foreground. The setting was readable in English and
remained on after reopening in Simplified Chinese.

A separate Observe run held a Done banner on the native full-screen external
display for more than six seconds by hovering. Turning the setting on hid
that hovered window; the banner on the ordinary built-in display then
expired, confirming that the old window did not leave its timer paused.

This verifies the passive mode and explicit Monitor in the tested setup.
It does not qualify Respond, shared Spaces, other physical display modes
or new screen-sharing cases.
