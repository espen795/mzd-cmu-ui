# SPLASH - custom boot / shutdown / loop videos for the CMU (firmware v74.00.324)

> **DRAFT - testing only.** These videos replace `/jci/resources/TranLogo.ivf` (boot),
> `ExitLogo.ivf` (shutdown) and - via the `splashloop` guard module - the visible boot
> loop. Install path: `guard/` (module `splash` / `splashloop`), see
> `guard/docs/MODULE-SPLASH.md` and `guard/docs/MODULE-SPLASHLOOP.md`.

## What is shipped

- `splash/out/TranLogo.ivf` (506573 B, VP8 800x480, 24 fps, 120 frames = 5.0 s) - boot video
- `splash/out/ExitLogo.ivf` (263557 B, VP8 800x480, 24 fps, 71 frames = 2.96 s) - shutdown video
- `splash/out/LoopK3.ivf` (1108498 B, VP8 800x480, 30 fps, 1344 frames = 44.8 s) - boot loop
  (intro once + 10 seamless cycles; replaces `newLoopLogo.ivf` on the same surface)
- `splash/preview/K3-{boot,shutdown}.{mp4,gif}`, `splash/preview/K3-loop.mp4` - previews

The same three videos are also in the guard payload (`guard/cmu/modules/splash/payload/`,
`guard/cmu/modules/splashloop/payload/`), so a plain `guard-install.sh` ships them.

> **Note on origin:** these are original renders, but the boot video's first frame and the
> loop's hold frame are derived from the stock boot screen, and the boot/shutdown videos
> end/start on frames derived from the B2 background (`HomeBg.png`). Mazda logos are
> trademarks of Mazda Motor Corporation; this project is unofficial and not affiliated
> with or endorsed by Mazda.

## Concept K3 ("Kodo light lines")

Boot: factory emblem frame -> vignette/reflection fade -> S-curved light lines sweep
through the chrome -> chrome tears into horizontal bands and dissolves into the lines ->
the lines converge into one horizon at y=240, silver turning into B2 red `#C8102E` ->
the horizon contracts to a spark at x=640 (under the HomeBg glow) -> the B2 home
background (`HomeBg.png`) fades in -> exact HomeBg as the last frame (what the GUI draws,
so the video-to-UI handoff is invisible).

Shutdown: the reverse, starting on exact HomeBg and ending black.

Loop (`LoopK3.ivf`): 0.4 s of the factory loop frame (so the player swap is invisible),
then the K3 boot intro over the still-running factory-loop background, then 10 seamless
4 s cycles: the HomeBg glow breathes, one thin silver Kodo line sweeps under the glow, and
a B2 spinner (comet arc with a small red head, 1 rev/s) replaces the factory spinner - so
it stays clear the system is still loading. Every moment is a soft handoff to the UI.

## Rendering your own from YOUR OWN stock dump

The render pipeline is in `splash/` (`render.py`, `concepts.py`, `geom.py`, `car_bp.py`,
`logo_variants.py`, `trace_logo.py`). It needs frame 1 of **your own** `TranLogo.ivf` and
your own `newLoopLogo.ivf` - never use anyone else's dump:

```bash
# 1. put your own CMU dump in stock/ (see stock/README.md), then:
export MZD_STOCK=/path/to/this/repo/stock
mkdir -p $MZD_STOCK/splash
python3 splash/trace_logo.py        # reads $MZD_STOCK/v74/jci/resources/TranLogo.ivf
                                    # -> $MZD_STOCK/splash/{plate.png,logo_alpha.png,trace.json}
# decode frame 0 of your own newLoopLogo.ivf for the loop hold frame:
ffmpeg -i $MZD_STOCK/v74/jci/resources/newLoopLogo.ivf -frames:v 1 $MZD_STOCK/splash/newLoopLogo-f0.png
# 2. render (concept 3 = K3):
python3 splash/concepts.py --concept 3 --kind boot     --preview --ivf   # -> splash/out/TranLogo.ivf
python3 splash/concepts.py --concept 3 --kind shutdown --preview --ivf   # -> splash/out/ExitLogo.ivf
python3 splash/concepts.py --loop --preview --ivf                         # -> splash/out/LoopK3.ivf
```

Encoding: `ffmpeg -c:v libvpx -an -f ivf`, VP8, exactly 800x480, 24 fps (boot/shutdown) or
30 fps (loop, same as `newLoopLogo`), IVF header byte-identical to the factory files
(bytes 24-31 fixed up after encoding). Keep each file < 2 MB. Wrong codec/resolution makes
`splashplayer` crash - `reset_board=no` in sm.conf saves the board (black intro, boot
continues).

Files under `stock/` are gitignored: **no factory images or videos are committed here**.
The shipped `splash/out/*.ivf` are the finished K3 renders (see the trademark note above).

## On-car behavior notes (measured on v74.00.324)

- `tranlogo` (`splashplayer -q -t TRANLOGO_SURFACE -z 700 /jci/resources/TranLogo.ivf`)
  starts ~23-25 s after boot; `exitlogo` (z=800) plays at shutdown.
- The factory boot loop (`newLoopLogo.ivf`, NEWLOOPLOGO_SURFACE, z=1700, started by init
  at ~5.8 s) sits **above** TranLogo (z=700): without the `splashloop` module the custom
  boot video is hidden under the factory loop until the intro ends (~26 s). With
  `splashloop` armed, the loop itself is replaced, so the K3 intro is visible from ~12 s.
- The very first firmware logo (`LoopLogo.ivf`, ~5 s) is out of scope (starts before any
  hook can run).
