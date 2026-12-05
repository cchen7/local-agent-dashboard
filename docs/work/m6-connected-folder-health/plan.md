# M6 I4 — Show the verified hook folder

Branch: `fix/m6-connected-folder-health` · SPEC §19.1, ISL-73.

Show the active hook folder in Island Settings only after Connected has
opened its authorized spool. An unavailable or disconnected reader must
not show a cached directory as active.

Keep the explicit Finder action. Recheck the current bookmark, expected
host path, and saved directory identity before asking Finder to reveal it.
Do not reveal a same-path replacement or a stale view's selection.
Invalidate the old connection on failed revalidation without granting a
replacement folder. No new permission, agent writes or Respond count.

Verify a valid directory and a structurally valid but replaced one using
a disposable spool, then verify the signed Settings actions on the
authorized macOS host. Run SDM and obtain independent review.
