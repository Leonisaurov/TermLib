# PTY application audit

- Result: **12 checks, 12 pass, 0 fail**

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `hello.renders` | 820 bytes |
| PASS | `hello.idle.cpu` | 0.01s CPU in 2s idle (limit 0.5) |
| PASS | `hello.input.after.timeouts` | 10 bytes after idle |
| PASS | `hello.resize.alive` | poll=None |
| PASS | `hello.clean.exit` | exit=0 |
| PASS | `hello.termios.restored` | restored=True |
| PASS | `studio.renders` | 1655 bytes |
| PASS | `studio.idle.cpu` | 0.05s CPU in 2s idle (limit 1.0) |
| PASS | `studio.input.after.timeouts` | 238 bytes after idle |
| PASS | `studio.resize.alive` | poll=None |
| PASS | `studio.clean.exit` | exit=0 |
| PASS | `studio.termios.restored` | restored=True |
