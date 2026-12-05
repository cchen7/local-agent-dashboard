# M6 · Verify and restore the constrained Island fallback

Branch: fix/m6-island-viewport-fit · ISL-82, ISL-87, NFR-I7, SPEC §19.3.

Check modeled fit at the remaining display sizes and Dock placements,
including a simulated notch center and external origin. Keep those
observations distinct from real displays. Use independent expected
coordinates and both relevant height constraints.

On the one current physical built-in display, use the existing SyntheticQA
viewport cap to check Monitor and all three supported approval surfaces.
Exercise a short fallback and an adequately tall, narrow view under English
and Simplified Chinese and both host appearances. Prove the fixed actions
are visible without scrolling and that a fallback has an Open Dashboard
action. For tight Write and Plan requests, review and approval must not
become available unless their detail view fits. Reproduce any missing
fallback before fixing it.

Use the actual packaged helpers and pinned Claude in a disposable local
replay. No approval or tool execution, global user preferences, additional
permissions or display changes. Verify signature, Swift tests and native
behavior, and obtain independent review of the final commit before merge.
