# M6 I3 — Native read-only approval details

Branch: `feature/m6-native-approval-preview` · SPEC §19, ISL-21, ISL-81/82.

Project already-normalized unified diffs, command/cwd fields and MCP
arguments into passive, bounded views. Preserve old/new line numbers,
cap the displayed diff at 200 rows and pretty-printed MCP arguments
at 40 lines, with an explicit Dashboard overflow action. Redact
complete inputs before display limits. Mask diff sides independently
so assignments and multiline secrets remain hidden after their
diff markers are removed. Hide sensitive structured argument fields.

Exercise the actual opt-in signed SyntheticQA panel with an English
long diff, a Simplified Chinese constrained viewport, command/cwd
and MCP fixtures. Keep fixed controls visible. Verify no fixture
source in ordinary Release. Do not register real request sources,
change access, render active commands or add approval decisions.
Client payload mapping and actual Respond remain separate gates.
Obtain independent review of the final SHA before merging.
