# M6: Verify the caller of a scoped Claude CLI hook

The test verified the exact signed Claude Code CLI **2.1.337** both on disk
and as the live immediate parent of a callback. The explicitly scoped
`--settings` invocation used a hook command that replaces its shell with the
test witness (`exec`). Its sibling used the same user settings and workspace,
but did not enter the permission hook. This verifies a caller check and a
launch shape; it does not enroll Respond or turn an identity into consent.

## Identity check

The tested binary's SHA-256 was
`75b51a9f6ec341865954479a8ea2096e4831222816712b51bb32ace1ee45657f`.
The code requirement pins the Apple-anchored signature, identifier
`com.anthropic.claude-code`, Anthropic Team ID `Q6L2SF6YDW` and arm64 code
directory hash `8d57b333eb134eaeb205350d5e9bdf772e7c40c2`. The old path or
filename is not identity evidence. Static validation checks the sealed file
before launch preparation; dynamic validation checks the live code object
rather than re-reading the file at a path. See Apple's
[dynamic validation reference](https://developer.apple.com/documentation/security/seccodecheckvalidity(_:_:_:)).
Both checks disable network access. The caller proof reads the kernel's
same-user PID and creation stamp, checks the code and rechecks the stamp
and immediate parent. It does not walk through an intervening shell or use
an identity supplied by the hook payload.

## Actual isolated observations

| Case | What was verified |
|---|---|
| Static candidate | The exact installed signed image passed strict verification under a network-restricted sandbox. An unrelated signed system executable was rejected. |
| CLI with explicit `--settings` and `exec` | The recorded parent PID matched the verified attached CLI pane. Live code passed. Reusing the real PID with a changed creation stamp was rejected. |
| Concurrent CLI without `--settings` | Same disposable HOME, workspace and user configuration. Both sessions produced the shared prompt witness; only the opted-in CLI entered the permission callback. |
| Callback behind a retained shell | The recorded parent did not match the CLI pane and no caller identity was returned. |
| Unrelated direct invocation | The separately signed test witness received matching synthetic fields from an unrelated process, but did not accept the caller. |

The waiter was a real CLI on attached synthetic PTYs with fixed loopback
replies, not a model or commercial account. The opted-in, non-opted and
shell-wrapped CLIs preserved native Write prompts for at least 2 s and wrote
no marker or tool result. The test callback always exited without decision
output, including on a match. The initial pilot used a prompt matcher for
an older marker name and stopped without a tool result; the corrected run
matched the actual distinct fixture names. Shared settings bytes were stable
after the disposable workspace trust and theme setup.

The matching static specimen took about 158 ms for validation in this run;
the live direct-parent comparison took about 9 ms. These are individual
observations, not an NFR-I2 distribution. Do not put an entire static image
validation in the latency-sensitive callback on the strength of these values.

A [separate disposable launch-permit test](M6-RESPOND-INVOCATION-BINDING.md)
checked a specific pre-exec process/session binding and stale permit rejection.
This caller-identity scope does not check the lifetime of a future enrollment across a
subsequent exec, or make validation and reply delivery atomic. It does not
validate a CLI version other than the pinned one. Keep the identity check
separate from explicit invocation enrollment, user decisions, response
liveness checks and other clients. No production hook entry was added and
no personal configuration changed.
