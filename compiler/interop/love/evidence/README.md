# L1 evidence

Captured by `love/ci_love_native.sh` on the development machine (x86-64
Linux, LÖVE 11.5 built against the LuaNC SDK, Xvfb + Mesa llvmpipe +
openbox).  These are **local** artifacts, not GitHub Actions artifacts: the
CI run of the same script is pending the runner queue.  They are kept here
because the CI artifacts are ephemeral and the claim must be checkable.

| File | What it is |
| --- | --- |
| `frame.png` | the game's own framebuffer capture (`love.graphics.captureScreenshot`), 640x480, 227 unique colours |
| `screen.png` | an independent X11 screenshot of the virtual display (`import -window root`), 800x600 |
| `run.log` | the game's state log at exit |

`run.log`:

```
reason=escape frames=511 elapsed=2.380 keys=5 moves=3 bounces=1 ball=282.2,108.9 paddle=363.5 paddle_start=270.0 poison=rejected
```

Reading: 511 `love.update` calls with real delta times; three Right key
events (`moves=3`) moved the paddle from 270.0 to 363.5; the ball bounced
once against the paddle (`bounces=1`); the 'p' probe asked
`love.filesystem.load` for a module that was never compiled and the strict
loader rejected it (`poison=rejected`); Escape ended the loop with exit
code 0.  The two captures are non-blank and come from different paths (the GL
framebuffer read-back and the X server), so "a window was drawn" does not
rest on a single source.

This is L1 only: physics, audio, shaders, video, threading and networking
are linked but not exercised by this game (roadmap L2-L4).
