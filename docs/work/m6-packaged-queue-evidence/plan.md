# M6 · Record the packaged Claude queue evidence

Branch: docs/m6-packaged-queue-evidence · NFR-I6, ISL-11–12, ISL-20–25, SPEC §19.3.

Update the development gates with the signed candidate and packaged-helper
results for the existing mixed queue. Distinguish the 30 synthetic Monitor
lifecycle records, ten live pinned CLI processes, and fixed loopback replies.
Report the decision count and verify no execution for unanswered requests.
Record the separate compact idle case only if it passes on the same candidate.

The report must identify the tested source and its matching main tree and
retain the boundaries for real-provider, installation, and release evidence.
No code, product configuration, permissions, or requirements change.

Run SDM verification, validate the report's local links, and obtain an
independent review of the final SHA against sanitized receipts before merge.
