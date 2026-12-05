# M6 I3 — Verify Claude plan exit choices and fallback on the real CLI

Branch: `docs/m6-claude-plan-wire` · EXP-I1/I2, ISL-40–41, SPEC §19.

Use the pinned CLI in plan mode, a fixed loopback provider, a native attached
PTY and fresh disposable settings. Give it only a synthetic plan. Compare
which native actions the actual version offers and what the CLI records or
allows after each explicit choice. With no decision, test empty output and a
real timeout; the native approval must remain available, the mode must stay
Plan and no subsequent edit may execute. Test any documented hook response
against the native reference and record mode and tool outcome independently.
Only a deliberate test choice permits a disposable marker write; no command
execution, remembered approval, or user profile change is in scope.

Keep ordinary App integration, real models, broader permissions and
production Respond out of scope. Preserve negative results and get an
independent verdict on the exact candidate before integration.

## Evidence

[The pinned CLI report](../../reports/M6-CLAUDE-PLAN-WIRE.md) records twelve
cases. It distinguishes Auto from the observed non-menu `acceptEdits` mode,
compares native and hook behavior, and records the originally incomplete
Messages result observer and its correction. The production hook stays off.
