# Independent Studio PTY boundary audit

- Product root: `/home/runner/work/TermLib/TermLib/quality/.work/product`
- Result: **3 checks, 3 pass, 0 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `clipboard.default-deny-no-osc52` | exit=0 bytes=2450 osc52=False |
| PASS | `clipboard.opt-in-emits-osc52` | exit=0 bytes=2489 osc52=True encoded=True |
| PASS | `quit.cancels-running-child` | pid=3644 alive_before=True alive_after=False studio_exit=0 |
