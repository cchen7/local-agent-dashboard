# M6 I2 — Pin a registered bridge publication to one spool

Branch: `fix/m6-pin-bridge-publication` · SPEC §19, BR-2, ISL-50/73, NFR-I3.

Reproduce the gap between checking an installation ID and opening the
spool paths for writing. The non-blocking helper must use the same anchored
spool and its pinned queue and recovery directories for both checks and
publication, revalidate current names and registration, and never write an
old event into a replacement spool or queue. Preserve the silent exit and
no-recreate behavior. Do not change schema, access, hooks or permissions.

Test the deterministic directory replacement and revoked registration
boundaries. Verify the actual packaged helper via the existing isolated
installer/benchmark; keep any measured timing failures and limits explicit.
Obtain independent review of the final SHA before merging.
