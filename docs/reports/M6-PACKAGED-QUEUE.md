# M6: Packaged Claude queue under Monitor load

The signed SyntheticQA App built from
`64980b069ad5fcc58fe7817323886c9bd5b13e4a` matched the source tree
of `main@7428387fd336f09b76926f73955f9e1fa578c36d`
(tree `e3c51f1245909df7a2de9ec23ebe69c61a93a98f`). Before the run,
the artifact and both packaged helpers were checked by digest and strict
signature verification. The App also refused a launch without `--synthetic`.

A native folder selection granted access to one new private spool. Claude
review was off initially and enabled for the test. The App consumed synthetic
Connected lifecycle records representing 30 running Monitor sessions. Ten
real Claude Code 2.1.337 CLI processes in separate disposable profiles
received fixed loopback replies. Their Write, AskUserQuestion and ExitPlanMode
requests entered the same spool through the packaged `adb-hooks` and
`adb-hook`. Each request matched its launch permit, tool, reader and
120-second review window. No substitute permission helper was used.

| Check | Observed result |
|---|---|
| Full queue | The head Write and nine read-only waiting rows matched the live spool's order, with all 30 running sessions visible in the Monitor count. The Dashboard kept key focus. No request had produced a tool result. |
| Collapse and reopen | Native mouse clicks collapsed the queue to a badge of 10 and reopened the same head and waiting order. No request was answered. |
| Decision | One click on the head Write's Allow produced one matching synthetic file, one local tool result and one provider result. |
| Fallback | Returning the next Question, Plan and Write to their terminals advanced the queue one request at a time. Disconnect released the remaining six. All nine unanswered clients stayed in their native prompts with no local or provider tool result and no execution marker. |

With no running Monitor sessions and a test viewport constrained to
380 × 175 pt, three live requests folded into the compact pending indicator.
The badge retained the count and reopened the same head. Disconnect
returned all three to their native prompts with no results and hid the idle
Island. The constrained viewport is a software check, not a display mode.

This is representative NFR-I6 evidence for the packaged path. It does not
measure NFR-I2 latency, terminal input under load or duplicate sounds.
Real-provider behavior, other client versions, clean-account startup and
distribution still require their own evidence.
