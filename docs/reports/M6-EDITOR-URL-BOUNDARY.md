# M6 I2 — Editor folder URL and process identity (ISL-51)

The current Island card Jump activates the recorded running process.
It does not send an editor folder URL. This preserves the process
boundary but leaves the VS Code folder part of ISL-51 open.

On macOS 27.2.1, a signed sandboxed sender handed an encoded,
synthetic folder URL to a separate disposable sandboxed app with
its own test-only scheme. Neither program had Automation or network
access. For the live target, the URL reached the verified PID and
kernel start stamp.

The target then exited. With the verified process gone, the exact
same `NSWorkspace.open(_:withApplicationAt:configuration:)` call
launched a different process of that bundle and delivered its URL.
The test kept `createsNewApplicationInstance`,
`allowsRunningApplicationSubstitution` and `promptsUserIfNeeded`
set to `false`. Checking the returned PID can
detect the replacement after delivery; it cannot prevent delivery.
See Apple's [configuration
documentation](https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration/createsnewapplicationinstance).
The test forced the gap between a successful process check and
dispatch. It did not estimate how often it occurs in practice.

Separately, the signed SyntheticQA runtime exercised a Connected
VS Code card with a deliberately absent recorded PID. It displayed
the unavailable state, kept the Dashboard in front and showed no
success receipt. The probe did not observe an editor launch. This
validates the negative app-level path, not real VS Code folder
delivery. The native URL experiment used only the disposable
handler; no VS Code URL was sent, and ordinary editor settings
and permissions were not changed.

Keep the verified-process behavior until the folder-opening policy
is resolved. The test does not qualify automatically sending a
folder URL from the card.
