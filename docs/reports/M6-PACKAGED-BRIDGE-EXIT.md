# M6: Packaged lifecycle bridge exit comparison

The current notarized helper completed all 1,728 valid calls within the
50 ms NFR-I3 bound in this comparison. The earlier helper reproduced an
overrun cluster with four workers, not the two original serial overruns.
Neither result establishes the cause of the earlier failures or an
unconditional wall-time bound.

| Package | Workload | Samples | p95 (ms) | Maximum (ms) | Above 50 ms |
|---|---|---:|---:|---:|---:|
| Earlier Developer ID | Serial | 1,152 | 11.270 | 18.635 | 0 |
| Earlier Developer ID | Four workers | 576 | 11.723 | 59.626 | 4 |
| Current notarized | Serial | 1,152 | 12.217 | 38.895 | 0 |
| Current notarized | Four workers | 576 | 11.249 | 19.617 | 0 |

The table combines three fresh, paired runs per package with alternating
package order. Each run used 384 sequential and 192 four-worker calls,
covering start, prompt and end for Claude and Copilot. The parent recorded
monotonic launch-to-collection time and nearest-rank p95. Each run used
an inherited offline sandbox, the actual installed link and an exact
packaged helper. No App reader or real agent process was running. All
3,456 valid calls produced their exact private event records and exited
silently. The 36 separate rejection controls left the queue unchanged.
Uninstall restored the disposable configs.

The reference Developer ID package came from
`75cded72f4201f69928409da5c1341d563b5c66f`. The current notarized
package came from `7fd3c51ea3e8a8ecc11f468fba491736bfd29651`, with
no ordinary helper source changes through `main@80ec00a`. Both archives
and their embedded helpers were verified before use on an arm64 Mac
running macOS 27.2.1.

The four slow reference calls were all session starts in the second
four-worker round. They started within 2.399 ms of each other and their
parent wait intervals overlapped for 46.683 ms. The measured wall times
were 50.786–59.626 ms; child CPU was 8.898–10.328 ms. Spawn took at most
2.433 ms and stdout/stderr collection at most 0.099 ms. Most elapsed
time fell between delivering stdin and observing child exit. Those
measurements do not distinguish child scheduling, blocking I/O or a
delay in the parent's observation of exit.

One separate follow-up pair bracketed the saved event-creation timestamp
with host wall and monotonic clock readings to distinguish time before
and after event creation if a delay returned. None of its 1,152 valid
calls exceeded 50 ms, so it did not identify a delayed phase.
[Recorded summaries and timing details](M6-PACKAGED-BRIDGE-EXIT.json)
keep this follow-up separate from the primary comparison.

The [original 67.61 and 157.09 ms serial results](M6-CONNECTED.md#packaged-bridge-timing-br-2-br-4-nfr-i3)
remain observed failures. These runs do not time the live client, the UI,
or an approval hook, and do not qualify clean-account launch or distribution.
