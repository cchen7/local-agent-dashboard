# M6: Packaged Claude response latency

The signed App and its packaged helpers completed 20 trials each for Write
Allow, Send answers and manual plan approval. All 60 results arrived within
the 500 ms NFR-I2 limit. This extends the [separate fixture helper
measurement](M6-RESPOND-LATENCY.md) to the packaged path.

| Decision | Samples | Failures | Median (ms) | p95 (ms) | Maximum (ms) |
|---|---:|---:|---:|---:|---:|
| Write: Allow once | 20 | 0 | 104.188 | 144.735 | 147.868 |
| Question: Send answers | 20 | 0 | 90.067 | 102.671 | 105.741 |
| Plan: Approve and review edits | 20 | 0 | 87.871 | 108.166 | 110.824 |

The table uses nearest-rank p95 and includes every attempted sample in the
planned series. The [individual measurements](M6-PACKAGED-RESPOND-LATENCY.json)
are in run order, with setup trials omitted.

The runner recorded the start immediately before posting mouse-down to the
verified foreground SyntheticQA App's decision button. It recorded the end
when a fixed loopback provider parsed the first matching tool result from
Claude Code CLI 2.1.337. Both endpoints used the host's monotonic clock; five
calibration reads per run fell between the controller's enclosing timestamps.
No launch time or clock adjustment was subtracted. This interval includes
mouse-up, helper processing and local transport. It is an upper-bound
observation of CLI unblocking for these successful decisions, with draft
preparation outside the interval.

Before clicking, each trial checked that the bound CLI session was waiting
with no response, tool result or execution marker. It then matched the local
CLI record to the provider result. Write produced exactly the synthetic marker.
Question used click-only selections and returned the three expected answers.
Manual plan approval delivered the reviewed plan and still left a separate,
unanswered native Write prompt without writing a file.

The signed SyntheticQA App from `7fd3c51ea3e8a8ecc11f468fba491736bfd29651`
matched the product tree of `main@9c1c56479d37d708aa4d7d71b79c0afa65d6e5eb`.
The App and both packaged helpers were checked by digest and strict signature.
All runs used a native grant, disposable profiles and one outstanding request
at a time on an arm64 Mac running macOS 27.2.1. They used no desktop keys or
input-source changes.

These results apply to the pinned packaged client with fixed loopback replies.
They do not measure a real provider, latency under concurrent queue load,
other CLI versions, denial or release timing, event-to-visible latency, or
distribution. The [packaged queue report](M6-PACKAGED-QUEUE.md) covers the larger
queue separately.
