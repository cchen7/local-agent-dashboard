# M6 I4 — Show a verified Jump confirmation

Branch: `feature/m6-jump-feedback` · SPEC §19, ISL-51 and ISL-55.

After a confirmed Jump, close the Monitor and show a brief, non-activating
confirmation on the initiating display. App-level success lists only the
app. A confirmed precise selection adds the verified tab/split metadata when
available. No raw titles or paths appear. An unavailable, canceled, or stale
destination must never show success. Banner Jump follows the same success rule.

Verify app activation in an isolated native target, precise and fallback
presentation in the signed synthetic driver, expiry, focus preservation,
English/Simplified Chinese, and no success on failed activation. The toast
does not intercept the user's clicks. Do not enable precise Automation, any
new permission, or the oldest-waiting shortcut before verified request
support. Obtain independent review of the final SHA before merging.
