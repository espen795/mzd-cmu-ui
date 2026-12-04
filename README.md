# mzd-cmu-ui (B2 overlay + guard + splash) - Mazda Connect CMU alternative UI layer - firmware v74

> **DRAFT - for testing only. Under active development. Not ready for daily use.**
>
> Things change and break between commits. Only install this if you can recover your CMU
> (serial console / SSH) and accept the risk. **Recovery: see [guard/docs/RECOVERY.md](guard/docs/RECOVERY.md)
> (USB sticks UI-OFF / SPLASH-OFF / LOOP-OFF / OEMPLUS-OFF work without SSH).**
>
> **Built and tested for firmware v74.00.324 only.** The build refuses a GUI dump that does
> not match the v74 md5 list.
>
> Development of this project was **AI-assisted** (code, docs and renders generated with
> AI tooling) and hardware-verified on a real CMU where stated.

An alternative dark "B2" theme/UI layer for the Mazda Connect CMU (head unit) on firmware
**v74.00.324**, plus a permanent-install boot guard and custom boot/shutdown/loop videos.

Two ways to run it:

1. **Runtime inject (RAM-only, nothing survives a reboot)** - a bind-mounted overlay
   replaces hook-enabled copies of four ecoenergy app templates in a copy of `/jci/gui`
   under `/data_persist/oemplus-test/gui`, bind-mounted over `/jci/gui` at runtime. Toggled
   from an in-car panel under **Applications > Fuel consumption**. Revert = unmount +
   reboot (or hold Mute+Navi 10 s).
2. **Permanent install via `guard/`** - a small modular boot guard (started from the
   existing `gui-early.sh` hook via a shim) bind-mounts the same overlay (as a full GUI
   copy built on the CMU) and/or the splash videos at every boot, with crash counters,
   health checks, a mount gate and USB recovery sticks. Uninstall = `guard-uninstall.sh`.

**Stock files are never overwritten on disk.** All mounts are RAM-only; a reboot with the
guard disarmed/uninstalled is factory stock.

## What it looks like

![B2 UI overview: home, lists, settings tabs, now playing](docs/overview.png)

Rendered in the headless test harness (real v74 GUI code + overlay in headless Chromium).
On-screen labels are Dutch because it was developed on a Dutch-locale car.

Boot/shutdown/loop video previews (concept K3):
![K3 boot](splash/preview/K3-boot.gif) ![K3 shutdown](splash/preview/K3-shutdown.gif)

## Status

Current version: **inject-v2.3 + guard v2 + splash K3 (2026-12-04)** - see
[CHANGELOG.md](CHANGELOG.md) for details per version.

**Tested on the car** (real CMU, firmware v74.00.324, stationary supervised sessions
2026-11-26..2026-12-04):

- v1.1/v1.3 runtime inject: mount, browse, reversing camera, revert + reboot OK (2026-11-26/27).
- v2.1 B2 via the **guard**: home auto-mounts at boot (`uib2=mount@~22 s`,
  `OEMPLUS-B2-AUTO ... runtimeOn`, no `State Timeout Error`), **permanent install works**,
  `arm uib2 auto` after healthy boots, UI-OFF/UI-ON sticks behave (one boot each).
- **K3 shutdown video works** on the car (ExitLogo bind mounted at 21 s, plays at shutdown).
- **K3 boot video (TranLogo) plays but is hidden under the factory boot loop**
  (`newLoopLogo.ivf`, z=1700 > tranlogo z=700) until the intro ends ~26 s - that is why the
  `splashloop` module exists (replaces the loop itself).
- **"Switch UI" click did nothing in v2.1/v2.2 on the car** (the swap landed on the stock
  callback path); fixed in **v2.3** (handled in the stock `_menuItemSelectCallback`).

**Harness-only (proven in the headless harness, not yet on a car):**

- v2.3 "Switch UI" fix (node test 106/0), static B2 home via selector, mount gate.
- `splashloop` boot loop replacement (LoopK3) - module built, bb119 harness 85 scenarios
  419/0, on-car P1-P4 test procedure in `guard/docs/MODULE-SPLASHLOOP.md` still to run.
- The mount gate (`mount_gate=intro`, guard/docs/MOUNT-GATE.md).

| Part | What | Status |
|---|---|---|
| B2 home | Alternative home screen (clock, app rows, context panels), replacing MainMenuCtrl; **static in v2.0+** (selector picks B2/stock per boot) | Tested on the car (v1.1+v1.2; v2.1 permanent via guard) |
| v1.2 banner/clock | Top 64 px reserved for the notification banner, B2 banner style, nav street-name banners suppressed | Clock confirmed on the car; banner styling harness-proven |
| P0 base | `body.OemplusB2` class + submenu CSS loader + protected-screen guard + base CSS/assets | Tested on the car (v1.3); guard flap fix harness only |
| P1 list | List2 screens (checkboxes/radios/toggles/sliders/scrollbar) | Tested on the car (v1.3) |
| P2 dialogs | Dialog3 popups (buttons, progress, PIN, splash dialogs), opaque since v1.4/v1.5.1 | On the car v1.5.1 (opaque fix verified 2026-12-01) |
| P3 tabs/sliders | TabsCtrl tabs + arrows, sliders, 150x100 buttons | Tested on the car (v1.3) |
| P4 media/input | NowPlaying4/Ump3, DialPad, on-screen Keyboard | Radio Now Playing tested on the car (v1.3) |
| P5 eco | Fuel consumption / eco status / energy flow / effectiveness restyle, indirect TPMS bubbles | On the car v1.5.1; warnguide CSS (B2Sub-80) v2.1 harness only |
| P6 phone | Call screens, incoming call; MDI handset icons (v2.0+) | Harness only (v2.0 icon rework) |
| Terminal item | "Terminal" in Applications (systemApp.js patch, part of the uib2 copy) | Works via guard/uiterm on the car |
| Trip & driving style | "Trip & driving style" panel with live data from a companion server at `192.168.0.1:8765` (car-internal USB-ethernet link; server not in this repo - see [mzd-toolkit](https://github.com/espen795/mzd-toolkit)) | Tested on the car (v1.5.1, live 2026-11-30) |
| Switch UI | "Switch UI" item in Applications toggling B2 <-> stock at runtime | **v2.3 fix harness-only; did nothing on the car in v2.1/v2.2** |
| guard v2 | Permanent install: modules uib2/uiterm/splash/splashloop, sticks, shim, install/uninstall/status, mount gate | uib2+splash car-tested 2026-12-03/04; splashloop harness-only |
| splash K3 | Custom TranLogo/ExitLogo/LoopK3 videos (IVF/VP8 800x480) | ExitLogo car-tested; TranLogo plays but hidden under factory loop; LoopK3 harness-only |

Harness v2.3 (headless Chromium, real v74 GUI code): node static test **106/0**, bb119
guard suite **85 scenarios 419/0**, shell checks under busybox 1.19, static Presto/ES5
check OK. Still open: messaging/scroll-detail/tuner screens, animated spinner (Presto
cannot animate a div background).

## Repo layout

- `src/OemplusInject.js`, `src/OemplusInject.css` - injection core + the in-car toggle panel.
- `overlay-src/` - files added on top of the stock dump: B2 MainMenu control/CSS, status
  bar / SBN styling, `common/oemplusb2/css/B2Sub-00..80-*.css` skin files,
  `common/oemplusb2/js/B2DriveView.js`, generated PNG assets (`B2EcoCarPhoto_B.jpg` is a
  neutral placeholder - drop your own 800x416 JPEG there).
- `tools/` - host + on-CMU scripts: `make_overlay.py` (builds `overlay/` from your own
  dump in `stock/` + `src/` + `overlay-src/`, patches the 4 ecoenergy templates
  byte-exactly, verifies md5), CMU copy/mount/revert scripts, asset generators,
  `check_presto.py` (ES5/Presto static check).
- `harness/` - headless test harness (`harness/lib/hlib.py` + per-suite `run_*.py`;
  `harness/build_root.sh` builds `harness/root-stock`/`root-inject` from `stock/`).
- `guard/` - the permanent-install boot guard (see [guard/docs/GUARD.md](guard/docs/GUARD.md)):
  `cmu/` payload (core + shim + modules + K3 videos in the splash payloads), `tests/`
  (bb119 chroot harness + node test + synthetic fixtures), `tools/`, `docs/`
  (RECOVERY.md, ROLLOUT.md, MODULE-SPLASH.md, MODULE-SPLASHLOOP.md, MOUNT-GATE.md).
- `splash/` - the video render pipeline + shipped K3 videos (`splash/out/`) and previews
  (`splash/preview/`); see [docs/SPLASH.md](docs/SPLASH.md) for concept + how to render
  your own from your own stock dump.
- `stock/` - **your own CMU dumps go here** (gitignored except README); nothing proprietary
  is committed.
- `docs/overview.png` - UI overview; `docs/DESIGN.md` - architecture;
  `docs/TESTING-ON-THE-CAR.md` - build, harness and on-car test procedure.
- `CHANGELOG.md` - per version: what changed, what was tested on the car, what is
  harness-only.

## Related projects

- [mzd-toolkit](https://github.com/espen795/mzd-toolkit) - root/SSH on v74, terminal
  trigger, the companion live-data server for the trip panel.
- Upstream inspiration: [Trevelopment/MZD-AIO](https://github.com/Trevelopment/MZD-AIO),
  [Trevelopment/cmu-autorun](https://github.com/Trevelopment/cmu-autorun),
  [mzd-evo/mzd-connect-1-root](https://github.com/mzd-evo/mzd-connect-1-root).
