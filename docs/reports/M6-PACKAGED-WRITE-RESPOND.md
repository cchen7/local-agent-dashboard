# M6: Scoped Write review in the packaged Respond path

The App starts with Write review off. An explicit, volatile Settings opt-in
on the selected private folder starts a different reader lease; disconnect,
disabling the control, changing folders or quitting withdraws it. The user
can copy a command for a new pinned Claude Code 2.1.337 session. The App does
not run that command, and the installer does not add a PermissionRequest
entry to shared agent settings.

The packaged `prepare-respond` command requires that reader before preparing a
private launch permit and invocation settings. The hook checks the bound live
signed CLI parent, session, permit and same reader owner. It then admits only
`Write` in the qualified permission mode. It displays the target and masked
proposed contents without reading the old file. A clipped preview, ambiguous
path after display cleaning or omitted content control bytes disables Allow;
the Terminal remains the source for reviewing the full operation. Normal
credential masking in displayed contents is labeled separately.

Only an explicit decision on the visible queue head is sent. The hook rechecks
the accepted permit, live reader owner and request deadline before returning
its reply. No decision is sent on release or validation failure. These checks
do not make App validation and the CLI's subsequent execution atomic.

## Signed qualification

The executed source used build input commit
`1480b1a2c3360abfbacf366c2ae231abfb35b13e`. Later report-only changes did not
alter App, package, tool, project or signing inputs.

The isolated signed UI ran the same Write opt-in controller as the ordinary
App. Its two packaged helper executables were byte-for-byte identical to the
ones in the local arm64 Release build. The signed test app selected its native
private folder bookmark. The exact Claude Code CLI **2.1.337** ran only in
disposable configurations with fixed loopback replies. No production service,
account or real agent configuration was used.

The first lossy-path recheck exposed an incremental packaging fault: a changed
Swift source was missing from an old Xcode input list, so the App rebuilt but
its embedded executables remained stale. The build phase now recompiles and
signs both helpers on every build. The unchanged DerivedData directory was used
to verify that the phase ran and that both installed helper hashes changed;
then the rebuilt signed package was exercised. The old bundle did not qualify.

The following checks use the rebuilt packaged path:

| Case | Observed outcome |
|---|---|
| Default off | Preparation refused before creating invocation settings. The packaged callback exited even with stdin held open, without writing or answering. |
| Explicit Allow | The selected folder and live owner matched the scoped invocation. The spool held masked display text, not the synthetic token. Collapse/reopen stayed unanswered. The actual physical Allow produced one exact Write and matching CLI result. |
| Copied settings and session | Another actual copy of the signed CLI used byte-identical settings and the same session in a separate disposable profile, but did not enter the mailbox or execute. |
| Disable the switch | The signed App withdrew the reader. The callback exited and the native prompt remained, without a result or marker. |
| Replaced permit | Substituting a byte-identical ticket inode before clicking Allow left the native prompt available. Neither the App's old presentation nor the copied file authorized the result. |
| Ambiguous target | A two-space filename would look like a different one-space filename after normalization. The rebuilt review could release to Terminal, but Allow was disabled. |
| Deadline | A live pending Write remained unanswered. The request's deadline was 60 seconds and the CLI reported the matching packaged hook finished after 60,046 ms. The native prompt remained without a result or marker. |

This qualification is for the pinned Write path, not question or plan
registration, a real provider, a clean ordinary installation or release
publication. The preview masks known credential patterns; it is not a guarantee
that every kind of confidential string is recognized.

Hourly cleanup of abandoned permission previews and launch artifacts, the
complete packaged fault matrix, and real provider release evidence remain
separate gates. The release executable was built and its helpers were checked;
the normal user's installed App was not launched or changed.
