# M6 I4 — Import a local sound pack

Branch: `feature/m6-sound-pack` · SPEC §19.1, ISL-62–64.

In Settings › Island, choose a local folder containing a version-one
`manifest.json` and referenced WAV or AIFF files of at most two seconds each.
Validate the entire pack before copying it into the App container. Do not
keep or reopen the selected source: a valid pack survives source removal
and an App relaunch. Restore the built-in sounds with one action.

Omitted events keep their built-in sounds. Existing volume, mute,
per-event choices and foreground suppression apply to imported sounds.
An invalid pack must explain why it was rejected and leave the previous
pack intact. Import only authorized, local regular files from the chosen
folder; reject aliases/symlinks and traversal. No new permissions or
dependencies, no audio downloads, and no new Respond behavior.

Verify a good short WAV/AIFF pack, persisted reload, built-in fallback,
restore, and malformed, too long and escaping file rejection. Exercise the
native folder picker and playback with wholly synthetic inputs, run SDM
and signed App guards, and obtain independent review of the final SHA.
