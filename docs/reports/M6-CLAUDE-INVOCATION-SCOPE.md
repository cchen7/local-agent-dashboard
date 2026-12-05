# M6: Claude CLI permission hook registration by invocation

An explicit `--settings` file registered a test `PermissionRequest` only for
its own invocation of Claude Code CLI **2.1.337**. Other CLI invocations using
exactly the same disposable user settings and workspace did not enter that
permission command. The only write occurred after an explicit Allow in the
signed **SyntheticQA** App. This experiment provides a candidate isolation
mechanism for that launch path. The [separate caller identity test](M6-RESPOND-CLIENT-IDENTITY.md)
verifies the live signed CLI at an explicitly scoped callback. The ordinary App and its installer do not
register or accept permission decisions.

## Setup and controls

- CLI SHA-256: `75b51a9f6ec341865954479a8ea2096e4831222816712b51bb32ace1ee45657f`.
  The signed test helper SHA-256 was
  `b0eff3aa703710a6ff83199542dbab8f1907771a22332291f0a3c904cf01ce6b`.
  The signed SyntheticQA App came from the reviewed [PR #93](https://github.com/cchen7/local-agent-dashboard/pull/93)
  head `b1d13c07f1f9fa22149f7bf476def652ffdd6eaf` and was verified before launch.
- Each CLI used an attached test PTY, a unique session ID, a unique Write path
  and its own fixed-response loopback listener with a synthetic credential.
  The CLI processes could read the fixture and both settings files; the tests
  verified that reads from outside the fixture in the owner's home and access
  to another listener's port were denied. No real model or account was used.
- Each invocation selected `--setting-sources user`. The shared settings
  asked for `Write` permission and registered the same non-blocking
  `UserPromptSubmit` sentinel. It recorded one matching session ID per run,
  proving that none of the siblings skipped the common file. Only the opted-in
  CLI and the later sensitivity control received the separate `--settings`
  file containing the permission hook. It recorded entry **before** passing
  stdin to the signed helper, so the helper's guard could not hide a leak.
- The first cold start performed theme and workspace setup through its private
  PTY and added `theme: auto` to the disposable settings. The initial stricter
  byte comparison identified that write. The retest checked that only this
  setting changed during onboarding and recorded the baseline after onboarding,
  before launching the scoped CLI. Shared settings bytes and inode, profile
  directory identity and the override file matched at the end of the retest.

## Observed results

| Invocation | Shared prompt hook | Permission command entered | Native prompt and effect |
|---|---:|---:|---|
| Non-opted CLI already waiting | 1 | 0 | Its native Write prompt stayed visible through the scoped approval and for 2.004 s after the scoped result. No write or tool result. |
| Scoped CLI with override | 1 | 1 | Its own native prompt was observed with no write and no tool result before the decision. Exactly one mailbox request matched this CLI. A physical click on Allow produced the exact marker bytes and one successful tool result. |
| Non-opted CLI started during the live request | 1 | 0 | It had its own native prompt before Allow and still did afterward. No extra mailbox request, write or tool result. |
| New non-opted CLI after both concurrent paths stopped | 1 | 0 | Its native prompt stayed unanswered for 2.000 s, with no mailbox request, write or tool result. |
| Override with a deliberately mismatched session and path | 1 | 1 | The entry recorder saw the hook and the CLI reported exit zero, but the helper did not mark the input valid or publish a request. Native prompt; no write or tool result. |

The native folder grant selected the disposable spool. The panel presented the
one scoped request without taking dashboard focus, and quitting the test App
removed the heartbeat. No desktop keyboard input was needed. No personal
settings, production hook or ordinary App permission was changed.

Anthropic's current [CLI reference](https://code.claude.com/docs/en/cli-reference)
describes `--settings` as applying to the session. That description does not
establish what any other version, spawned session, invocation wrapper, desktop
client, provider or tool does. This result is for explicitly launched CLI
processes and one fixed `Write`. It does not qualify installing a blocking hook
in shared user settings, or enable Respond. Question and plan delivery and
native fallback remain separate gates.
