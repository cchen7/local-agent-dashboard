# M6 I4 — Jump from the Done banner

Branch: `fix/m6-done-banner-jump` · SPEC §19.1, ISL-60 and ISL-50–51.

Show the recorded terminal and an app-level Jump in a Done banner when
there is a trusted Connected start from before that indexed turn. Reuse
the verified instance and validity checks from the failed-turn banner.
Keep Open in Dashboard available when the terminal is unknown or gone.

An unconfirmed update, later prompt, replaced scope, SessionEnd or loss
of privacy eligibility must never turn an old banner into a link to a
different terminal. A normal waiting-to-completed refresh of the same
confirmed turn keeps the same target. Keep the existing Done timer,
hover pause, sound, and independently verified failure behavior.

Verify confirmed Done (including waiting for reply), Observe fallback,
both safe retention and revocation, then use a signed native completion
fixture to verify the two actions. No new permissions or scripting.
Run SDM and obtain independent review before merging.
