# Changelog - mzd-cmu-ui (B2 overlay + guard + splash)

> DRAFT project, firmware **v74.00.324**. "Tested on the car" below means: run on a real
> CMU in a stationary car during a supervised test session. "Harness" means: proven in the
> headless harness only (real v74 GUI code in headless Chromium / bb119 chroot), **not yet
> on a car**. Development was AI-assisted; car results are hardware-verified.

## v2.3 + guard v2 + splash K3 (2026-12-04) - CURRENT DRAFT

### Tested on the car (2026-12-03/04 sessions, guard-v2 bundles 6-10)

- **Permanent install via the guard works**: push tar -> md5 -> `guard-install.sh` ->
  shim on the gui-early path -> reboot: `uib2=mount@~22 s`, `OEMPLUS-B2-AUTO ...
  runtimeOn`, no `State Timeout Error`. `arm uib2 auto` after healthy boots (health =
  Opera alive @180 s). UI-OFF stick = exactly one stock boot; UI-ON re-enables.
- **v2.1 B2 home auto-mount at boot** (full GUI copy over `/jci/gui`, built on the CMU at
  install/arm): cold boot to Home 3x = B2, start on radio/AA/nav = B2 home, reversing
  camera OK, incoming call/popups/eco OK.
- **K3 shutdown video works**: `splash=mount@~21 s` (bind of TranLogo.ivf + ExitLogo.ivf),
  ExitLogo plays at shutdown.
- Mount gate observed live: in one late-kit boot (guard t0 = 28.3 s) both splash and uib2
  were refused (`=deadline`/`=gate`) and the car got the factory UI that boot - fail-open
  as designed.

### Known car findings

- **K3 boot video (TranLogo) plays but is hidden under the factory boot loop**
  (`newLoopLogo.ivf` on NEWLOOPLOGO_SURFACE z=1700 vs tranlogo z=700) until the intro ends
  ~26 s. The `splashloop` module exists to replace that loop (see below).
- **"Switch UI" item did nothing on the car in v2.1/v2.2** - the swap callback landed on the
  stock path and the log showed the stock selection instead of `oemplusuiswap`.

### Harness-only (not yet on the car)

- **v2.3 "Switch UI" fix**: the swap is now handled inside the stock
  `_menuItemSelectCallback` (node static test 106/0, presto check OK, bb119 292/0).
- **Static B2 home** (v2.0+, "Fable-B"): the GUI copy's `MainMenuCtrl.js` is a generated
  file (stock + B2 + selector in IIFEs) so Home is B2 or stock at boot without runtime
  swapping; `systemApp.js` carries the autostart block.
- **`splashloop` module** (LoopK3.ivf as replacement boot loop, own splashplayer on the
  factory surface/pidfile, watchdog backstop): bb119 harness 85 scenarios 419/0; on-car
  P1-P4 procedure in `guard/docs/MODULE-SPLASHLOOP.md` still to run (default off).
- **Mount gate** `mount_gate=intro` (`/var/run/tranlogoend.pid` as "intro started" signal,
  uptime backstop): harness scenarios gate_open/closed/max/stale/uib2/uiterm/proven/between,
  plus dmesg backstop for late kit starts (`guard/docs/MOUNT-GATE.md`).
- v2.0/2.1 UI changes: MDI phone-handset icons (Apache-2.0 path data), warnguide B2 CSS
  (B2Sub-80), eco "ready" pill placement fix.

### guard v2 contents

Modules `uib2` (full GUI copy), `uiterm` (Terminal systemApp.js patch), `splash`
(TranLogo/ExitLogo bind mounts), `splashloop` (loop swap); recovery sticks UI-OFF/UI-ON,
SPLASH-OFF/ON, LOOP-OFF/ON, TERM-OFF/ON, OEMPLUS-OFF/ON; `guard-install.sh`,
`guard-uninstall.sh`, `guard-preflight.sh`, `guard-status.sh` (status/verify/arm/disarm/
rearm/log/boots), shim `gui-early.sh`, md5 manifests (GUARD.md5 + per-module MANIFEST.md5),
bb119 chroot test harness. All scripts pass `sh -n`, `dash -n` and `busybox ash -n`.
Fails open everywhere: any doubt = not mounted = factory.

### splash K3

`splash/out/{TranLogo,ExitLogo,LoopK3}.ivf` shipped (VP8 800x480, 24/24/30 fps, IVF headers
byte-identical to the factory files) + previews (`splash/preview/K3-*`). Render pipeline
in `splash/`; `docs/SPLASH.md` documents how to render your own from your own stock dump
(no factory images are committed; the shipped videos start/end on frames derived from the
stock boot screen and the B2 background - Mazda logos are trademarks of Mazda Motor
Corporation, project unofficial and not affiliated).

## v2.1 (2026-12-04, car-tested via guard bundel 7) - superseded by v2.3

- "Switch UI" item in Applications (toggles B2 <-> stock at runtime) - **did nothing on the
  car** (see above); warnguide B2 styling; GEREED pill under the car image.

## v2.0 (2026-12-01) - harness

- MDI (Material Design Icons, Apache-2.0) handset icons for the phone screens.
- Terminal item inside the B2 GUI copy (5th replaced file, `systemApp.js` md5-checked).

## v1.5.1 / v1.5 (2026-11-30/27) - v1.5.1 partially car-tested 2026-11-30/12-01

- Opaque dialog backgrounds (v1.5.1 fix, verified on the car 2026-12-01); trip & driving
  style panel with live data (tested live on the car 2026-11-30 via the companion server).

## v1.4 (2026-11-27) - harness only

- Guard flap fix, opaque dialogs, info-panel fit, dark media bar, eco (P5) + phone (P6)
  restyle, Terminal item.

## v1.3 (2026-11-26) - TESTED ON THE CAR 2026-11-27

- Submenu skins P0-P4; mount/browse/reversing-camera/revert all OK; findings fixed in
  v1.4 (dialog readability, transparent media bar, guard flap) and v1.5.1 (dialog opacity,
  verified on the car).

## v1.2 / v1.1 (2026-11-26/27) - v1.1 TESTED ON THE CAR 2026-11-26

- First car test (v1.1): overlay mounted, B2 home live, menus worked, camera OK, revert OK.
- v1.2: banner reservation/clock fix + banner styling + street-name suppression (clock
  verified on the car as part of v1.3).
