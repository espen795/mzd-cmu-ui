# GUARD v2 - permanent (boot-surviving) install for the B2 UI + splash videos

> **DRAFT - for testing only.** Firmware **v74.00.324 only**. The guard bind-mounts at boot
> (RAM-only; a reboot without the guard = factory). Recovery options are in
> [RECOVERY.md](RECOVERY.md) - read that first.

The guard is a small modular boot-guard that runs from a hook the system already has
(`/data_persist/dev/gui/gui-early.sh`, replaced by a shim that keeps the original as
`gui-early.sh.stock`). It never writes to the read-only rootfs. At every boot, for each
armed module: check -> mount -> verify, then a watch phase judges health (Opera alive at
180 s) and a crash counter. **It always fails open**: any doubt = module not mounted =
factory behavior.

## Modules

| module | `usbkey` (stick files) | what it mounts | order |
|---|---|---|---|
| `splashloop` | `LOOP-OFF` / `LOOP-ON` | starts its own `splashplayer` loop with `payload/LoopK3.ivf` on the stock loop surface, stops the factory loop (see [MODULE-SPLASHLOOP.md](MODULE-SPLASHLOOP.md)) | 3 |
| `splash` | `SPLASH-OFF` / `SPLASH-ON` | file-bind-mounts `payload/TranLogo.ivf` / `ExitLogo.ivf` over `/jci/resources/*.ivf` (see [MODULE-SPLASH.md](MODULE-SPLASH.md)) | 5 |
| `uiterm` | `TERM-OFF` / `TERM-ON` | bind-mounts a patched `systemApp.js` (Terminal item in Applications) over `/jci/gui/apps/system/js/systemApp.js` | 10 |
| `uib2` | `UI-OFF` / `UI-ON` | bind-mounts a **full copy of `/jci/gui`** (stock + overlay, built on the CMU at install/arm time) over `/jci/gui` | 20 |

`OEMPLUS-OFF.txt` on a stick disarms **all** modules for one boot; `-ON` files re-enable.
Modules with overlapping claims are never mounted together in one boot (e.g. `uib2`
already contains the `uiterm` patch in its copy).

## Layout

```
guard/
  cmu/                  the payload pushed to the CMU (tar this dir, verify with GUARD.md5)
    guard.sh            core: boot phase + watch phase (busybox 1.19 ash)
    guard-lib.sh        shared functions, path vars at the top (test harness overrides them)
    guard-install.sh    install/upgrade on the CMU (atomic per-file placement, md5 manifest)
    guard-uninstall.sh  back to pre-guard state (shim swap-back; --purge removes data)
    guard-preflight.sh  READ-ONLY applet check before install
    guard-status.sh     status | verify | arm <mod> [once|count N|auto] | disarm | rearm | log | boots
    guard.conf          tunables (all numeric keys)
    GUARD.md5           md5 manifest of the installed files (checked by the shim at boot)
    shim/gui-early.sh   the hook shim placed at /data_persist/dev/gui/gui-early.sh
    modules/<name>/     mod.sh + module.conf + MANIFEST.md5 + payload/
  tests/                bb119 chroot harness (busybox 1.19.0, namespace-isolated scenarios)
  tools/splash-payload.sh  host tool: put your own .ivf files into the splash payload + regen MANIFEST
  docs/                 RECOVERY.md, ROLLOUT.md, MODULE-SPLASH.md, MODULE-SPLASHLOOP.md, MOUNT-GATE.md
```

## Install (short; full procedure in [ROLLOUT.md](ROLLOUT.md))

1. On the host: build the uib2 overlay (`python3 tools/make_overlay.py` with your own
   v74 dump in `stock/`), copy `overlay/` into `guard/cmu/modules/uib2/payload/overlay/`,
   regenerate `modules/uib2/MANIFEST.md5` and `GUARD.md5`.
2. Push `cmu/` to the CMU (e.g. `/data_persist/oemplus/guard-push/`), verify with
   `md5sum -c GUARD.md5`.
3. On the CMU: `sh guard-preflight.sh`, then `sh guard-install.sh <push-dir>`.
4. Activate the shim (keeps the original): move `gui-early.sh` to `gui-early.sh.stock`,
   copy `shim/gui-early.sh` to `/data_persist/dev/gui/gui-early.sh`, reboot.
5. `guard-status.sh arm uib2 once` -> reboot -> verify -> `arm uib2 auto`.

## Recovery sticks (no SSH needed)

Create empty files on a FAT32 stick, plug it in before/during boot:

- `UI-OFF.txt` - stock UI for one boot (then `UI-ON.txt` to re-enable)
- `SPLASH-OFF.txt` - factory boot/shutdown videos for one boot
- `LOOP-OFF.txt` - factory boot loop for one boot
- `TERM-OFF.txt` - no Terminal item for one boot
- `OEMPLUS-OFF.txt` - ALL modules off for one boot

See [RECOVERY.md](RECOVERY.md) for the full matrix, including `guard-uninstall.sh`.
