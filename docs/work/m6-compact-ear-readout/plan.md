# M6 I4 — Keep the compact Island readable

Branch: `fix/m6-compact-ear-readout` · SPEC §19, ISL-4, ISL-70, ISL-87–88.

With Compact ears on, the collapsed Island's 36-point wings should have the
activity mark and session count. Keep the existing readout preference for the
Standard ears. The expanded Monitor and completion banners keep their full
layout. Do not change screen configuration, settings persistence or access.

Use the signed baseline and candidate with an isolated synthetic index.
Switch the readout and Compact independently; read back the count and
selected preference, and verify 36-point wings centered within 2 points on
the actual notch screen and the no-notch screen, with settings in English
and Simplified Chinese and host appearance in light and dark. Capture only
verified synthetic panel windows if the existing permission permits. Do not
classify the untested physical sizes or other Dock/lid states as passed.
Obtain independent review of the final SHA before merging.
