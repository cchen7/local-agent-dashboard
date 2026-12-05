# M6 I3 — Native read-only plan presentation

Branch: `feature/m6-native-plan-preview` · SPEC §19, ISL-40, ISL-81/82.

Project bounded Markdown into a native display model for plan review.
Preserve headings, paragraphs, ordered and unordered lists, inline code,
fenced code and simple tables. Mask before parsing and again for visible
text across formatting runs. Strip link and image attributes; no browser,
filesystem access, session content or action dispatch is part of rendering.

Exercise a 300-line synthetic plan in the signed SyntheticQA Island with
pinned header/footer, scrollable content and the short-body summary fallback.
Verify parsing boundaries and masking, light/dark host appearance or the
fixed Island treatment, and pinned controls at normal and capped size.
Keep the fixture opt-in and compile it out of ordinary App builds.
Do not add real request sources, controls that approve/deny, permissions,
response files, client claims or blocking hooks. Obtain independent review
of the final SHA before merging.
