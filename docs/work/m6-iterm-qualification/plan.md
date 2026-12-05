# M6 I4 — Native iTerm2 selection qualification

Branch: `docs/m6-iterm-qualification` · SPEC §19, EXP-I6, ISL-52–55.

Use the official signed iTerm2 3.7.9 executable in a private fixture,
without installing it in Applications. Scope the separately signed QA
host to the isolated process and use genuine fixture PTYs. With at
least 10 tabs and one split, check that selecting the tab and selecting
the session can both be read back as the expected stable ID and TTY.
Check rejection of a removed reference if the fixture permits it.

Capture the exact target build, preparation boundary, and observed gate
results. Do not equate QA evidence with ordinary-App Automation, or infer
Apple Terminal behavior from iTerm2. Limit this PR to evidence and obtain
independent review of the final document head.
