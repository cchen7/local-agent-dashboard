# M6: Packaged Connected event-to-visible latency

The native Monitor showed all 64 tested prompt events at 29→30 running
sessions. Both Claude and Copilot met the 300 ms NFR-I1 p95 limit in this
isolated run. The same test records prompt helper exit separately.

| Lifecycle source | Samples | Missed | Visible median (ms) | Visible p95 (ms) | Visible max (ms) | Helper exit max (ms) |
|---|---:|---:|---:|---:|---:|---:|
| Claude | 32 | 0 | 47.303 | 51.377 | 51.684 | 12.638 |
| Copilot | 32 | 0 | 42.000 | 49.723 | 49.974 | 12.850 |

The table uses nearest-rank p95. The [individual measurements](M6-PACKAGED-VISIBLE-LATENCY.json)
include both interleaved 32-sample series. Pilot runs and two warmups are separate.

An offline process launched the installed packaged lifecycle helper with
synthetic prompt input. The timer started immediately before launch. The
end was the first native accessibility observation of the exact card within
the visible Monitor panel and the 30-running header. Both used the same
host monotonic clock. For every sample, the target was absent at 29 before
launch and the Monitor returned to 29 after the corresponding end event.
The inherited sandbox was already in place; the interval includes helper
launch, spool delivery, App update and observation.

The Developer ID installer and helper came unchanged from the notarized
App-only build at `7fd3c51ea3e8a8ecc11f468fba491736bfd29651`. The App in
the native run was signed SyntheticQA at `4ac5118046310215354bb409dad8c12f06aa9f9b`,
based on `main@80921d0de3033fda46e65c9bfba9acc764b33ec8`. A fixed alternate
private fixture location kept the helper from receiving the /tmp symlink
form of a disposable home. The App still required a native grant for the
exact spool. The regular QA grant continued to work without the option,
and the option was absent from the arm64 Release executable.

The runner verified 285 lifecycle journal writes individually and verified
that compaction retained exactly the 95 expected session-end records. Uninstall
restored the disposable configs. No desktop keys, input-source changes or
real agent profiles were used. The run did not launch the ordinary App.

The observed prompt exits were below 50 ms for these samples. The earlier
67.61 ms and 157.09 ms observations in the [packaged bridge report](M6-CONNECTED.md#packaged-bridge-timing-br-2-br-4-nfr-i3)
remain failures of the previously observed bound. The [previous NFR-I1 run](M6-CONNECTED.md)
used a separate test helper and a per-event sandbox launcher; the two runs
are not a like-for-like speed comparison. This result does not qualify hosted
agents, burst timing, approval delivery, clean-account startup or other displays.
