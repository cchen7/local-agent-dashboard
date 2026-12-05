# M6 I4 — Display-paced working indicator

Branch: `fix/m6-island-cadence` · SPEC §19.3, NFR-I5.

The collapsed working indicator currently advances four times per second.
Interpolate between the existing marks using the system animation schedule,
retain the one-second cycle, and keep a static mark with Reduce Motion.
Do not schedule this animation for idle, expanded or compact-ear states
where the indicator is not shown.

Use the signed baseline and candidate on the same display to compare
actual frame changes in an app-filtered crop of the indicator. Record
the observed rate and display mode; do not retain captured pixels or
generalize to untested refresh rates. Run SDM and obtain independent
review of the exact candidate before merge.
