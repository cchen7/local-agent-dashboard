# M6 native evidence for the first Island release (0.2.0)

All runs on 2026-12-06, on a 13″ MacBook Air (Mac17,3, notched, 60 Hz) with a Dell U3223QE external display, macOS 27.
Display, Dock and mouse automation used a developer driver outside the App and test targets: session-only display
modes, window bounds from the window server, synthetic pointer events and accessibility reads. Display modes,
arrangement and Dock settings were recorded first and verified restored afterwards. Outside the ABC runs below, no
system keyboard events were posted and no input source was changed. The Respond runs sent keys to the CLI through
`tmux send-keys`: prompts, Enter, Shift-Tab and Escape.
Screenshots stayed on the test Mac.

## Display matrix (ISL-80–88, NFR-I7) — signed SyntheticQA from `e25ba9e`, synthetic data only

61 of 61 cases pass.

| Phase | Cases |
|---|---:|
| Monitor, a 10-request approval queue and a long plan × built-in 1024×640, 1024×666, 1280×800, 1280×832, 1470×956, 1710×1112 and external 1920×1080, 2560×1440, 3008×1692 | 27 |
| Dock left, bottom and auto-hidden × the three views × built-in 1024×640 and 1470×956 | 18 |
| Light English, dark and light Simplified Chinese × Monitor and queue × both displays (the 8 Chinese cases were re-run after fixing the driver, which first matched only the English window title) | 12 |
| Lid closed, external display only (primary): default Primary-display setting shows the Island there; the three views | 4 |

Each case checks the collapsed and expanded window: top at the display top (±1 pt); centred on the camera housing on
notched modes or on the display otherwise; inside the display; width ≤ display width − 32 pt; the expanded bottom at
least 12 pt above the visible-frame bottom and clear of a side Dock; and the pinned action (Open Dashboard or
Collapse) inside the window without scrolling. On notched modes both ears measured 111.5–112.5 pt (≤ 1 pt apart).
The queue and plan views here are the static previews: they draw Collapse but no Allow, Deny or plan Terminal button,
so the matrix does not cover those controls. Live decision controls were checked separately below, with the displays
in their original modes (the fixture runs on the external display only).

The small built-in sizes ran as real display modes of the 13″ panel, not as physical small panels. Not covered: the
SPEC sizes 1512×982 and 1728×1117 (nearest run: 1470×956 and 1710×1112) and 14″/16″ MacBook Pro notch alignment
(no hardware; DEV-163). ProMotion refresh rates (NFR-I5) are untested.

Observed, by design: the default display setting is Primary, so with the MacBook as primary the external display shows
no Island until "All displays" or "External displays" is chosen; in non-notch modes the pill sits over the menu-bar
centre and can cover status items (automatic compact ears need EXP-I8; Compact ears is manual).

## Capture exclusion (ISL-6)

With "Include Island in window sharing" off (window sharing state none), `screencapture` stills of the collapsed and
expanded Island and a 7 s `screencapture -v` recording (frame taken while the pointer expanded the Island) show no
Island. QuickTime itself was not run; it uses the same system recorder (inference, not tested).

## Decision arming (#124, ISL-22, ISL-30, ISL-41)

SyntheticQA mailbox mode with the developer permission fixture on a disposable `/private/tmp` spool. Arming delay
0.5 s (default double-click interval). All pass:

- A click on Allow 150 ms after the request expanded the Island decides nothing; a click after arming allows.
- A double-click on Allow with two queued requests allows the first; the second click, at the same position on the
  next request, decides nothing; Deny after arming denies it.
- A press held from before the request appeared and released after arming decides nothing.
- A double-click on "Prepare answers" whose second click lands inside the in-place "Send answers" sends nothing.

## Keyboard input with ABC (ISL-30) — signed SyntheticQA, mailbox fixture

A dedicated runner outside the App and test targets started the final run after two idle minutes. It recorded the
original input source, looked up only the already enabled ABC source and selected it for the whole run. Keys went
through the system HID event tap, like a physical keyboard, not to the process. Before each key the runner checked the
source, that the synthetic App was frontmost and the focused element. One check covered the whole ⌃⌥Space sequence
(about 160 ms); that hotkey reaches the app that registered it whatever has focus. Afterwards the runner restored and
verified the original source and checked that no modifier stayed held. All pass:

- From the Dashboard, ⌃⌥Space opened the pending question in keyboard mode. 2 chose the second option, Return moved
  on, 1 and 2 both chose options in the multiple-choice step, Return, 1, and Return prepared the answers. The
  Dashboard's focused element kept its value. Send after arming returned exactly those answers.
- In Other, typed ASCII text with Shift appeared verbatim in the native field; Return saved it, and Send returned it as
  the answer.

The deny-reason field was not typed into: only a Claude Respond Write request offers "Deny with reason…", and the
developer fixture cannot present one.

Two earlier attempts failed. In the first, keys posted directly to the process carried no window, so the preview
ignored them and a Return reached the synthetic Dashboard's search field. In the second, the shortcut was posted with
modifier flags alone. That left Control and Option held system-wide for about two minutes, until they were released
by hand. That broke the rule to send no input outside the synthetic App's verified focus (AGENTS.md, FIXED-INPUT-QA).
The runner now posts real modifier presses and releases and verifies that none stay held. Before the Pinyin waiver, a
Pinyin runner only read the current source and focus; it selected no source and sent no keys.

## Respond with the real service (candidate `2565769`, tree equal to `e25ba9e`)

Claude Code CLI 2.1.337 in an isolated `CLAUDE_CONFIG_DIR`, manual permission mode, invented prompts in a scratch
folder, per-launch commands copied from Settings. Respond was enabled only for the run and turned off after. All pass:

- Write → Allow in the Island writes the exact file and closes the native prompt; Write → Deny writes nothing and
  closes it.
- Question: a double-click on "Prepare answers" (second click inside the in-place "Send answers") sends nothing;
  Send after arming delivers the chosen option, which Claude repeats.
- Plan: a double-click on "Review full plan to approve" (second click inside the in-place "Approve and review edits")
  approves nothing; Approve after arming leaves plan mode and Claude continues.

The review timeout (default 60 s) returns an unanswered request to the terminal. Launching the versioned CLI binary
made macOS show its Local Network prompt for `claude`; the owner handled it (choice not recorded).

## In-App uninstall and reinstall on the owner's profile (DEV-161)

The owner used Settings › Island to uninstall and reinstall Claude on the real profile with the Developer ID
candidate. Read-only checks of file names, sizes, times and the App's own receipts: the uninstall restored a file of
the original size (the reinstall's backup has the pre-install size), the new receipt points to it, the status lists all
three agents as installed and the shared helper links stayed in place. Each install or uninstall leaves one backup file
next to the configuration.

## Not run

- Apple Pinyin in the Island's Other and deny-reason fields: waived by the product owner for 0.2.0 (DEV-163); the case
  stays open.
- ABC in the deny-reason field (see above): waived by the product owner for 0.2.0 (DEV-163); the case stays open.
- Clean-account first launch (DEV-163), translocated launch, notarization and BR-1 on the final 0.2.0 package: release
  steps.
