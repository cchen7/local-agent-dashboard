# M6: Current signed Connected idle resource use

Both rounds met NFR-I4 in the tested idle state: less than 0.5% of one
core and less than 30 MB of added peak physical footprint. The same signed
SyntheticQA App was launched separately with the Island disabled, in
Observe, and Connected to its exact empty disposable spool. Round two
reversed the order.

| Round | Window | Disabled CPU | Observe CPU | Connected CPU | Observe added peak | Connected added peak |
|---|---|---:|---:|---:|---:|---:|
| 1 | early | 0.0900% | 0.0422% | 0.1504% | -12.714 MB | +6.734 MB |
| 1 | settled | 0.0007% | 0.0014% | 0.0392% | +0.016 MB | +6.750 MB |
| 2 | early | 0.0375% | 0.0376% | 0.1469% | +0.213 MB | +20.513 MB |
| 2 | settled | 0.0015% | 0.0012% | 0.0377% | +0.131 MB | +7.766 MB |

CPU is sampled App CPU time divided by wall time, as a percentage of one
logical core. Added memory is the sampled peak physical footprint minus
the peak in the matched disabled launch for that round and window. A
negative difference reflects process-to-process variation, not a memory
saving claim. The [measurement summaries](M6-CURRENT-CONNECTED-IDLE.json)
include the absolute footprints, window lengths and heartbeat counts.

Each resource window lasted about 20 seconds, with a quiet gap of at least
eight seconds between them. The initial Connected windows began 4.175–4.542
seconds after the native picker closed, after Settings had closed. They do
not measure grant-dialog cost. The high-resolution CPU counters were
calibrated against a separate known CPU workload. The sampler verified the
same process birth and image identity throughout, with no desktop actions
during the windows.

The packaged installer registered only the disposable profiles, and
Connected required the native bookmark. The Dashboard remained idle with
all Island and Settings panels closed. The same reader heartbeat advanced
in both Connected windows and cleared on normal Quit. No callback arrived
during sampling; uninstall restored the original synthetic configs.

The exact signed SyntheticQA App came from `34eaf052a79c5a68e0ce83650595897a1a086ebc` and matches
runtime and build inputs at `main@d6d75046126364885bf8914d88098c0b57dd3d46`. This is a single-host empty-spool
comparison on macOS 27.2.1, arm64. It does not measure activity under load
or qualify hosted agents, clean-account startup, or other displays.
