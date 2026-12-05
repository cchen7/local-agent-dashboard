# M6 I2 — Keep Connected idle use within budget after granting access

Branch: `fix/m6-connected-idle` · SPEC §19.3, NFR-I4.

## Goal and scope

After selecting a disposable hook folder and closing Island Settings in the
same process, Connected stays within the Island idle CPU and memory budgets.
Preserve the installer and last hook event times as localized timestamps. Keep
folder authorization, bridge state, polling and heartbeat behavior unchanged.

## Acceptance and verification

- Record the observed regression and compare equivalent signed SyntheticQA
  builds with the same native folder grant. Verify the two Settings timestamps
  remain readable, the panel is hidden and the Connected heartbeat advances.
- Run fresh Disabled, Observe and Connected processes in two opposite orders.
  Measure 20 seconds of idle CPU and peak physical footprint in each. Observe
  and Connected must each use less than 0.5% CPU and add less than 30 MB to
  Disabled in both rounds. Verify Connected in the same process as its first
  folder grant; a bookmark restored on relaunch is not a substitute.
- Run SDM, build and signed launch guards. Obtain independent review of the
  final head before merging.

Only synthetic data and a disposable hook folder are used. Actual hooks,
Respond, personal settings and the broader display matrix are out of scope.
