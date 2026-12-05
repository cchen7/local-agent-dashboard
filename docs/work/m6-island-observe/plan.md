# M6 I1 — a live monitor without agent hooks

Branch: `feature/m6-island-observe` · FR-001 v0.3

Use existing local index data to show active sessions without a configuration
change or new permission. Hover or click on the panel to inspect them; opening
a session navigates to that exact session. Never infer permission requests or
terminal identity from the index. Keep the first runnable demo safe to exercise
from an isolated SyntheticQA build. Validate display fit, non-activation,
explicit navigation, privacy, transitions and idle overhead; record simulated
versus native evidence and any unavailable hardware separately. No hook
registration, agent-directory writes, networking or Automation.

The panel reads committed index updates even if the Dashboard window is closed.
Waiting on a reply is distinct from a pending permission. In Observe, a card
opens its exact Dashboard session, and the Needs you tab can never authorize a
tool. No terminal app is guessed. On a Done/Failed banner, usage and recorded
file edits are scoped to the latest indexed prompt; coarse counts and unknown
prices are omitted. No session-wide aggregate is presented as a turn total.

Use the indexed prompt to identify a turn, even when the observation skips an
intermediate Running snapshot. Wait for status inference to catch up with the
new index records before showing a completion. A reply or failure preview must
follow that prompt in file order (sequence, then event ID).

The isolated SyntheticQA build accepts its usual `--synthetic` and
`--synthetic-showcase` flags; enable this overlay with
`AGENTDASH_SYNTHETIC_ISLAND=1`. Other synthetic launches leave it disabled.
Native QA should verify the signed test bundle's launch guard first. Starting
with no existing history must not replay an old banner. When sessions end,
test one audible event even if the same turn moves from waiting to completed.
While another app has keyboard focus, hover, select filters and collapse;
only explicitly opening the Dashboard or Settings may activate it.
