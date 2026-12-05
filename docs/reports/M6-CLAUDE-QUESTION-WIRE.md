# M6: Claude CLI question delivery and native fallback

On Claude Code CLI **2.1.337**, a one-question `AskUserQuestion` ran through
an attached test terminal and a fixed loopback provider. A terminal answer
and the same explicit answer through `PermissionRequest` produced identical
matching `tool_result` blocks in both the CLI's local transcript and the
provider request. Empty output and timeout left the native questionnaire
open, without a result. An explicit user `ask` rule took precedence over the
hook's response; a caller must preserve that rule.

## Setup

The CLI SHA-256 was
`75b51a9f6ec341865954479a8ea2096e4831222816712b51bb32ace1ee45657f`.
Every case had a fresh disposable workspace, HOME, config directory, attached
PTY, session ID and fixed local listener. The launcher denied reads outside
the test fixture in the owner's home and connections to other loopback ports.
Only `AskUserQuestion` was available to the fixed prompt. The model frame was
predefined and did not contact a real provider. Callback cases registered hooks
only through the invocation's `--settings` file. A non-blocking `PreToolUse`
observer and the `PermissionRequest` fixture both matched the synthetic session
ID and question. Neither callback edited the CLI's personal settings.

The fixture's single question was “Which synthetic shape?” with “Blue square”
and “Red circle.” For the explicit hook answer, the driver first verified an
outstanding matching callback and zero tool results, then sent one fixture
answer. The hook returned an `allow` decision with `updatedInput` containing
the original questions and the answer mapped by question text. It returned no
permission updates. No default choice was sent. For the native answer, the
driver verified the attached PTY, matching questionnaire and selected test row
before sending Return to that PTY. No global keyboard input was sent.

## Results

| Case | What the real CLI did |
|---|---|
| Native with no hook | After 2.018 s unanswered, one explicit Return accepted “Blue square” and produced one matching result. |
| Explicit answer via `PermissionRequest` | The native questionnaire was observed. No result was received until the fixture supplied an explicit answer; the CLI then sent one result with the same question and answer as the native case. |
| Empty hook output | The CLI reported that the matching hook exited zero. The native questionnaire remained available for 2.019 s after the observed hook completion and prompt, with no tool result. |
| Hook timeout | The CLI reported that the matching hook exceeded its 2 s limit. The native questionnaire remained available for 2.114 s after the observed timeout and prompt, with no tool result. |
| Explicit answer with `permissions.ask` for the question tool | The CLI parsed the hook answer but reported that the ask rule overrode it. The native questionnaire remained available for 2.077 s after the observed hook completion and prompt, with no tool result. |

Both success cases had the same `type`, `tool_use_id` and `content` in the
local transcript. The three unanswered transcripts contained zero tool results
for the synthetic tool ID. Each success also had exactly one successful result
for that tool ID at the fixed provider; all three unanswered cases had zero.
No rejected provider requests were observed. The first attempt that expected
an answer while forcing an `ask` rule did not deliver an answer; the controlled
retest separated this negative case from default permissions rather than
removing an existing rule. Individual account configuration is never changed
for this route.

This confirms the wire path and fallback for one single-choice question on the
pinned CLI. It does not qualify the signed App's question editor, multi-select,
Other, multiple steps, plan exit, another client or version, or a real provider.
Respond stays off. Anthropic's current [hooks reference](https://code.claude.com/docs/en/hooks)
describes this use of `updatedInput`; the observations above came from the pinned
CLI and not from the documentation alone.
