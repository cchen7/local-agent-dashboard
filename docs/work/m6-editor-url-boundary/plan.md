# M6 I2 — Verify the editor URL launch boundary

Branch: `docs/m6-editor-url-boundary` · SPEC §19, ISL-51.

In a signed sandboxed local witness, validate URL delivery to a
running process and then reproduce dispatch after the verified
process exits. Use an isolated custom scheme rather than contacting
VS Code. Verify separately that the signed SyntheticQA runtime refuses
an absent editor on a real Monitor card, with no editor launch or
success acknowledgement.

Record the observed distinction between a process activation and a
URL open. Keep the project-folder requirement open; do not silently
restore automatic launch, change its policy, or request permissions.
Obtain independent review of the final document head and native
evidence before merging.
