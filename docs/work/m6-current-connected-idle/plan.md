# M6 · Verify idle CPU and memory on the current signed package

Branch: docs/m6-current-connected-idle · NFR-I4, SPEC §19.3.

Compare three independent launches of the same signed QA App per round:
Island disabled, Observe, and Connected to an empty disposable spool.
Alternate the order across two rounds. Use the actual packaged installer
on disposable configurations and a native bookmark for Connected. Verify
the Dashboard is idle, Settings and Island panels are hidden, and the
reader heartbeat advances and clears on normal Quit.

Sample one 20-second early idle window after native setup and a separate
20-second settled window. Record time from grant to sampling rather than
claiming to measure the authorization dialog. Preserve the measured start
identity, CPU timebase, physical footprint and timestamps. Require less
than 0.5% of one core and less than 30 MB of added peak footprint against
the matched disabled launch. Keep early, settled and control figures
separate. Report misses without excluding high values.

This uses no real session content, callbacks during sampling, desktop
keys, network or new permissions. It does not qualify hosted agents,
other display layouts or clean-account installation. Follow SDM and get
independent review of the exact result before merge.
