# M6 I4 — Fit the Monitor's compact cards and pinned controls

Branch: `fix/m6-monitor-fit` · SPEC §19.3 (ISL-81 through ISL-84).

## Goal

Keep the Monitor readable on short and narrow displays. Measure the room left
after the ears and pinned controls. Use compact rows when three full rows
cannot fit or the display is shorter than 760 pt. Keep a compact row's title,
activity and status inside its bounds. For two or more sessions, replace the
list with a summary when even two compact cards cannot fit; never hide the
Dashboard and Close actions. Hide inline key hints when space is constrained.

## Verification

- Cover the exact full/compact and one/two-row height boundaries.
- Compare signed SyntheticQA builds at deliberately capped viewport sizes and
  on the available physical displays. Verify localized labels and pinned
  controls above and below the thresholds; keep fixture-only geometry out
  of shipping builds.
- Run the package suite, Xcode build, signature and project guards; obtain
  an independent review of the final SHA.

No display setting changes, new permissions, request UI, or claims about
untested hardware combinations.
