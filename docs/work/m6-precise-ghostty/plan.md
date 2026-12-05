# M6 I4 — Precise Ghostty Jump

Branch: `feature/m6-precise-ghostty` · D-I4, ISL-52–55, EXP-I4 / EXP-I6

Keep app-level Jump as the default. For a qualified Ghostty build on a
qualified host OS, let the user opt into precise selection and explicitly
request per-target Automation consent. Show the candidates before acting
on an ambiguous match. Preserve the verified process identity and stable
terminal ID; never launch a replacement, select a recycled ordinal, send
a command or type into a terminal. Display only masked candidate text.

The separately signed QA host has demonstrated a unique working directory,
a same-directory ambiguity and explicit choice, script-off and no-consent
fallback, disappearing candidates and a restarted test process with 11
synthetic Ghostty surfaces. This is not qualification of the production
App or of Terminal or iTerm2.

Start with reversible app/UI wiring and injected native-driver tests. No
production entitlement change, consent request, public PR or merge is
authorized by the QA host's consent. Prepare the exact separate signed
candidate and request approval for only the justified production target
when ready. Repeat native qualification on that candidate, including
reorder and revoked-consent behavior. An independent reviewer must review
the exact head before merge. Keep other terminal targets unqualified
until their own tested cases pass.

The reversible wiring uses a driver that exists only in SyntheticQA to
exercise the native chooser. The ordinary App still routes at app level
and does not offer a precise opt-in until a qualified driver is supplied.
Dismiss or invalidate a pending request when its panel, connection scope,
recorded terminal, privacy snapshot, or opt-in changes. A canceled or stale
result cannot open choices, focus another candidate, or remember a choice.
The driver must recheck the request at dispatch, after asynchronous
preparation. For a panel opened by shortcut, accept a foreground handoff
only once dispatch has started and only to the same verified process;
other app switches dismiss the panel and invalidate the request.

Cancel in the chooser returns to Monitor and immediately refits the panel.
When dispatch is about to hand focus to a different process, release the
panel shortcuts before the send. Canceling an already started handoff
closes the old keyboard panel so a stale foreground snapshot cannot
register its shortcuts again.
