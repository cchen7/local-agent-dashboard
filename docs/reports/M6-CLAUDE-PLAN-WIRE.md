# M6: Claude CLI plan choices and native fallback

Claude Code CLI **2.1.337** offered three actions for the fixture plan:
**Yes, and use auto mode**, **Yes, manually approve edits**, and **Tell Claude
what to change**. An invocation-scoped `PermissionRequest` reproduced the
first two choices' mode and write behavior for this fixture. It could also
send fixed feedback while keeping Plan mode, although the result's wording
was different from the native feedback action. No decision left the original
approval pending in Plan mode. The test did not enable a product responder.

## Setup

The CLI SHA-256 was
`75b51a9f6ec341865954479a8ea2096e4831222816712b51bb32ace1ee45657f`.
Every case used a fresh disposable HOME, workspace, profile, session ID,
attached PTY and one fixed loopback provider. A sandbox denied reads from the
owner's home outside the fixture and connections to other loopback ports.
Only `ExitPlanMode` and `Write` were offered for the synthetic turn. The fixture
created one fixed plan at the CLI's allocated plan path inside the disposable
workspace. A separate marker tested what happened to the next edit. No real
model, personal settings, desktop keyboard input or ordinary App was involved.

The fixed provider sent an empty `ExitPlanMode` input. Both observed hooks
received `plan` and `planFilePath`, checked against that exact file, with
`permission_mode` set to `plan`. A non-blocking `PreToolUse` witness recorded
the permission mode of the subsequent `Write`. Setting a mode through the
hook used `destination: session`. In hook decision cases the wrapper waited
for a separate explicit fixture choice; before that, no approval or marker
was observed. In native cases the driver checked the selected label and
attached PTY before sending the choice there.

## Twelve observed cases

| Explicit choice | Recorded mode after choice | What the CLI did |
|---|---|---|
| Native **manually approve edits** and hook approval with `default` | `default` in both | Returned plan approval, then showed a **separate native Write prompt**. No marker or Write result without another decision. |
| Native **use auto mode** and hook approval with `auto` | `auto` in both | Returned plan approval; the next fixed Write produced the exact marker bytes and a successful result. This checks only this synthetic tool and fixed provider. |
| Native **tell Claude what to change** and hook denial with explicit feedback | `plan` in both | Returned a rejected-plan result containing the exact fixed feedback. The native result included an explanatory prefix; the hook result was the feedback alone. No write followed. |
| Hook approval with `acceptEdits` | `acceptEdits` | Approved the plan; the fixed Write succeeded. This mode was **not a native choice on the observed menu** and cannot be substituted for `auto`. |
| Hook approval with `updatedInput` and no mode update | `default` | Approved the plan and prompted separately before Write. Leaving the mode out did **not** stay in Plan. |
| Empty output, no-decision JSON, actual 2 s timeout, or explicit allow response without `updatedInput` | `plan` in all four | After the recorded hook completion or timeout, the native prompt stayed visible for at least 2 s. The local transcript and provider had zero plan results, and no Write was requested or executed. |

Approval results matched across the approved cases after replacing each
fixture's generated plan path. Some successful transcripts repeated an
identical plan result with the same tool-use ID; the test treats that as
one approval, and the marker had exactly one successful Write. A first pass
looked for the result only in the final Messages request element and missed
approvals that appeared in an earlier element. The rerun matched the actual
fixed tool-use ID across the entire user message sequence and independently
checked CLI mode records and the marker; the missed results were not counted
as successes in the first pass.

The observed approval menu is part of the compatibility boundary. Do not
infer modes from translated labels, approve by choosing a default, offer an
unadvertised mode, or treat a plan approval in manual mode as consent for an
edit. This evidence does not qualify plan choices in the signed App, another
provider, client, or build. Production Respond stays off. Anthropic's current
[hook reference](https://code.claude.com/docs/en/hooks) documents `updatedInput`
and session permission updates; the choices and results above were measured
on the pinned CLI.
