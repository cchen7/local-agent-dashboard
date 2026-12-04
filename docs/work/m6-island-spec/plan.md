# M6: agree on the Dynamic Island implementation contract (FR-001 v0.3)

Branch: `docs/m6-island-spec` · 2026-12-04

**Goal.** A developer can tell which island features need no setup, which need
user-installed hooks, and which must stay off until the agent's own prompt has
been observed on failure.

**Scope.** Align SPEC, developer instructions, the decision log and the M6
sequence with D-I1–D-I7 and the v0.3 display rules. Preserve the shipped
0.1.x contract. Only publish the product requirements; the maintainer's
original design material stays local.

**Acceptance and verification**

- Trace the seven confirmed decisions to the SPEC. Compare the current App,
  user-run installer and bridge boundaries, including what each may write.
- Give I0–I4 observable exits. List the per-agent evidence needed to enable
  Respond, the first no-hooks demo, and the display, latency and failure cases.
- Provide a review gate for each M6 PR: a non-author subagent reviews the
  exact candidate; material findings and any new head require another review.
- Check relative document links, whitespace and the changed-path list. Run
  the project guardrails; verify that runtime/build inputs are identical to
  the base. Record the independent review against the final SHA in the PR.

**Out of scope.** No island implementation, permission changes, new dependencies,
agent configuration or live experiments. The first runnable demo belongs to I1.
