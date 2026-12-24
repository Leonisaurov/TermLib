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
| `run.log` | the L1 game's state log at exit |
| `l2_frame.png` | L2 (Starfall) framebuffer capture, 800x600 after the resize |
| `l2_screen.png` | L2 independent X11 screenshot |
| `l2_run.log`, `l2_run2.log` | L2 state logs of two consecutive runs (persistence) |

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

## L2

`l2_run.log` (first run):

```
reason=escape frames=1128 elapsed=9.276 score=9 collected=9 spawned=31 contacts=85 anim_frames=71 image=32x32 sheet_frames=4 canvas=true shader=true font_sizes=2 audio_blips=9 music=true physics_bodies=35 keys=7 mouse_moves=3 clicks=1 resizes=1 resize_last=800x600 highscore_loaded=0 ship=400,440 saved=true
```

`l2_run2.log` (second run, same save directory): `collected=17`,
`highscore_loaded=9` - the score saved by the first run was read back, and
`saved=true` again.  Between the two runs the drive sends three Right keys,
moves the mouse, clicks once, types three unhandled keys and resizes the
window to 800x600; the logs show every one of them (`keys=7` includes
Escape, `clicks=1`, `resizes=1`, `resize_last=800x600`).

The numbers of frames and collected stars depend on the machine's speed;
the checks are on the capabilities being exercised, not on exact counts.
Video, threads and networking are still not exercised (roadmap L3-L4).
