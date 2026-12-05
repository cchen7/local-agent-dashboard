# M6: Native click to confirmed CLI response

This measures the signed **SyntheticQA** path for the affirmative Write,
question and manual plan approval cases. The NFR-I2 comparison is 500 ms;
this report lists both p95 and the maximum. The test did not enable production
Respond.

## Measurement

The starting timestamp was recorded immediately before posting an owned native
mouse-down to the verified visible decision button. This includes the press
through mouse-up. The end timestamp was taken when the fixed local provider
parsed the first matching `tool_result` request from the real attached CLI.
The measure includes helper wakeup, CLI handling, loopback transport and
provider parsing. It is an upper-bound observation of CLI unblocking for these
successful decisions, not a timestamp from the CLI's internal event loop.
Time spent choosing or preparing a draft is outside that interval.

Both endpoints used macOS `CLOCK_MONOTONIC`. For each measured batch, five Swift
probe timestamps fell inside their Python controller's before/after brackets.
The measured App and separately signed helper were unchanged. Before every
click the runner matched the pending request to its CLI session and checked
that there was no tool result, marker or response. It checked the exact Write
marker, question reply or normalized plan-approval result afterward. Manual
plan approval also had to leave a separate native Write prompt without writing.

## Exact environment

- Claude Code CLI **2.1.337**, SHA-256
  `75b51a9f6ec341865954479a8ea2096e4831222816712b51bb32ace1ee45657f`.
- Signed [#98](https://github.com/cchen7/local-agent-dashboard/pull/98)
  SyntheticQA from `af89b5cd413d35e8cfad7a8cef12184dc6984152`, whose tree landed
  unchanged in `af3b69a0af0c3711c25b624ecbc5c0badd36f190`. App executable
  SHA-256 `906444a7505a3e0b26ec49e4215e2b60d3cb7428589a35757e718a9ef7e5a6fe`;
  signed fixture SHA-256
  `9c9bffed24f4951c94f10703d6dcf7bb0761c47ce1dc120408604c8000ef76fb`.
- One arm64 Mac on macOS 27.2.1, one native test desktop, disposable workspaces,
  native folder selection and fixed local responses. One App and private
  spool per batch; a newly launched CLI session for each trial, retaining only
  that batch's disposable profile and workspace. No concurrent pending queue.
  The ABC source was used only for the question and restored after each batch.

## Results

The planned series completed all 60 trials without a missing result, over-budget
sample or unintended tool result. Table values are milliseconds. p50 is the
median; p95 is the nearest rank, computed from the original observations within
each path. For the question, both ten-trial batches are combined before ranking.
The two earlier Plan instrumentation trials (77.131 and 90.290 ms) are preserved
as a pilot and are not included in the planned series.

| Actual decision | Trials | p50 | p95 | Maximum |
|---|---:|---:|---:|---:|
| Write: Allow | 20 | 104.23 | 125.19 | 129.80 |
| Question: Send answers | 20 | 85.95 | 96.15 | 96.53 |
| Plan: Approve and review edits | 20 | 89.86 | 102.58 | 102.79 |

Every measured mouse-down timestamp also fell inside the controller's bracket
around that decision probe. The widest calibration bracket (374.15 ms, during a
question probe launch) was separate from the decision interval; the tighter
checks in the same batch bounded a possible cross-process clock offset to
between −2.54 and +12.73 ms. No launch duration or estimated correction was
subtracted from any observation.

All observed maxima stayed below the 500 ms NFR-I2 budget in this fixture.
This does not measure a real provider, a loaded pending queue, a production
Respond build, or denial, release and failure timing. It also does not measure
event-to-visible latency, which is a separate NFR. Keep the production gate open.
