# M6: Current working-indicator cadence on the built-in display

Both Standard and Compact matched the measured 60 Hz display in all six
formal runs. This extends the earlier external-display evidence to the
physical built-in notched display used here.

| Layout | Formal captures | Observed changes | Median changes/s | Click to visible |
|---|---:|---:|---:|---:|
| Standard | 3 | 679 | 60.00 | 93.022 ms |
| Compact | 3 | 681 | 60.00 | 82.933 ms |

The signed SyntheticQA App came from `34eaf052a79c5a68e0ce83650595897a1a086ebc`
and retained the product and build inputs at `main@2f89949`. Its binary digest
and strict signature were verified. The host was arm64 macOS 27.2.1 with one
online 1470 × 956 pt built-in display at 60 Hz. Display settings and existing
capture permission did not change; Reduce Motion was not active.

The observer counted changes in green indicator pixels across complete
ScreenCaptureKit frames of the one verified test App. The crop stayed
inside the left ear: 64 × 32 pt for Standard and 28 × 32 pt for Compact.
The window and physical display stayed fixed. No frames, audio, or
microphone data were retained. All six rates were within 5% of the
refresh rate, and the collapsed panel center was within 0.5 pt of the
measured notch center. The [per-run counts](M6-CURRENT-BUILTIN-CADENCE.json)
exclude the two pilots.

After capture stopped, a separately measured pointer click on the indicator
expanded the Monitor before the 300 ms hover delay in each layout, without
taking Dashboard key focus. No desktop keys were sent. The clicks are one
observation for each layout, not a latency distribution.

This result covers the tested built-in 60 Hz display and fixture only.
It does not qualify different refresh rates, the rest of the ISL-87
display matrix, Release behavior or clean-account startup.
