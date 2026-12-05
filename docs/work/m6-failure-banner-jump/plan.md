# M6 I4 — Jump from a failed turn

Branch: `fix/m6-failure-banner-jump` · SPEC §19.1, ISL-61 and ISL-50–51.

A failed-turn banner offers an app-level Jump if that turn has a currently
eligible Connected terminal. Link the failed prompt only to a supported
terminal captured at a provably earlier start in the same scope. Do not
rebind an existing banner after another start, end, loss of eligibility,
or expiration. Before activation, require the same banner, scope, and
running process. No new permission, precise tab selection, command
execution, or change to the copy and Dashboard actions.

Try a synthetic Claude turn with a known Connected start, then append a
failed result. The action appears in the native failure banner. If the
recorded process is missing, keep the error and Dashboard action visible.
Repeat with no current target or a start belonging to a later lifecycle:
the old failure must not offer a jump to it. Verify the app-only route and
the lifecycle/privacy counterexamples, build and test the signed candidate,
and obtain independent review of the final SHA.
