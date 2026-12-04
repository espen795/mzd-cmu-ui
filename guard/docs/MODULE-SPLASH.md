# MODULE-SPLASH - guard v2 module `splash` (custom boot/shutdown video, CMU v74)

**Date:** 2026-12-04 (boot-verify fix + state-loss fix 2026-12-04) - **Status:** built +
bb119 harness green (64 scenarios, 292/0). Host-only during development.
**Sources:** on-car splash research (paths, format, timing), boot-guard design 2026-11-30 +
decision 2026-12-03 (minimal boot phase); modules `uiterm`/`uib2` as templates.

---

## 1. What the module does

File-bind-mount **per file** of your own IVF video over the stock video in `/jci/resources/`:

| payload (optional per file) | target (claim) | when it plays |
|---|---|---|
| `payload/TranLogo.ivf` | `/jci/resources/TranLogo.ivf` | boot, `tranlogo` starts **~23 s** after boot (sm.conf line 164, `reset_board=no`) |
| `payload/ExitLogo.ivf` | `/jci/resources/ExitLogo.ivf` | shutdown, `exitlogo` (sm.conf line 172, `reset_board=no`) |

- **Only mount what is present**: each ivf is optional; at least one valid payload is
  required, otherwise `check` fails -> stock.
- Mount = `mount --bind <payload> /jci/resources/<name>.ivf` (busybox 1.19 file-bind).
  RAM-only: reboot = factory; `umount` = factory video.
- **No kit wait needed**: the splash is a loose file that does not touch the AA-kit/usbmgr
  (unlike `uib2`/`uiterm` which claim `/jci/gui`). The guard mounts in the normal order -
  `order=5`, before `uib2` (`order=20`) - well before the ~22.9 s tranlogo deadline.
- `LoopLogo.ivf`/`newLoopLogo.ivf` (init loop at ~5.2 s) are **out of scope**: the guard
  hook only starts at 10-13 s, too late for those.

## 2. module.conf

```
name=splash
usbkey=SPLASH                 # stick files SPLASH-OFF / SPLASH-ON (same convention as UI-OFF/TERM-OFF)
order=5                       # before uib2 (20) and uiterm (10)
claims=/jci/resources/TranLogo.ivf /jci/resources/ExitLogo.ivf
maxfail=3  proven_n=3  proven_soak_s=0  maxshort=20
health_at=180
check_budget_ms=1500  mount_budget_ms=1500  mount_deadline_s=20
mount_gate=intro  mount_gate_max_s=45
```

- `mount_gate=intro` (2026-12-04, see [MOUNT-GATE.md](MOUNT-GATE.md)): replaces the
  seconds deadline. Mounting is allowed while the intro (tranlogo) has not started yet -
  signal `[ -e /var/run/tranlogoend.pid ]` (0 forks; live measurement: mtime 00:00:26 =
  uptime 26 s, right after the tranlogo start at 25.289 s; `tranlogo_ready_flag` does not
  appear in the `/var/run` listing). Backstop `mount_gate_max_s=45`: too late = not mounted,
  **no fail++** (that drive gets factory UI, logged as `splash=gate` in `boots.log`).
  Without `mount_gate` the old `mount_deadline_s` behavior applies.
- Sticks: `SPLASH-OFF`/`SPLASH-ON` via `usbkey=SPLASH` (match is case-insensitive, extension
  allowed). `OEMPLUS-OFF`/`OEMPLUS-ON` = `all` also hits splash. `AA-OFF` does not hit
  splash but sets the kit marker `aa/DISABLE`.
- Crash counter/`maxfail`/`trial`/`proven`/`once`/`auto`/`disarm`/off-usb/L3-restart:
  **identical to the other modules** - the guard core handles that generically; the module
  only provides check/mount/verify/umount/health/fingerprint.

## 3. mod.sh phases

| phase | behavior |
|---|---|
| `check` | at least 1 payload present + IVF header OK; each target exists and is not already mounted |
| `mount` | one file-bind per valid payload; at least one bind must succeed (else rc1 -> stock) |
| `verify` | **boot-verify = mount check + size only**: bind in `/proc/mounts` AND `stat` size of the mounted target = size of the payload (0 heavy forks). **No md5 of the ivf** - md5 of a 1.2 MB ivf inside the 1 s mount budget timed out -> rc2 strictly counted. Mismatch -> `umount`; if that fails -> **rc2** (active, strictly counted). md5/header stay in `check`/`mount` (payload side) and `guard-status.sh verify|arm` (MANIFEST.md5) |
| `umount` | unmount all mounted ivf's (back to factory); umount error -> rc2 |
| `health <t>` | `t >= 180` AND Opera alive (`find_pidg opera`) AND at least 1 ivf mounted -> rc0; <180 -> rc3 (no verdict yet); else rc1. Same criterion as uib2/uiterm ("Opera alive"). The splash cannot crash Opera (`reset_board=no`), but a broken video must not hang either - mount gone or Opera dead = unhealthy -> crash counter |
| `fingerprint` | `splash:<size-tran>:<size-exit>` (e.g. `splash:506573:263557`) - **size-based, no md5** (the boot calls fingerprint within the mount budget). Must be valid state format `[a-z0-9._+:-]`, <= 64 chars - uppercase/`;` in the fp once made both state and `.bak` unreadable (state loss) |

**IVF header check** (`ivf_header_ok`, implicit in check/mount/verify via payload_ok):
bytes 1-4 `DKIF`, 9-12 `VP80`, bytes 13-14 LE = width **800**, 15-16 LE = height **480** -
read with `dd bs=1 count=16 | od -A n -t u1` (2 forks). Reject otherwise (per file; the
other file may still mount).

**Integrity (MANIFEST.md5)**: only at `guard-install.sh` / `guard-status.sh arm|verify`,
NOT every boot. A broken ivf is also rejected by the header check in `check`/`mount` and
otherwise caught by the crash counter.

**State-loss fix (2026-12-04)**: the splash fingerprint contained uppercase and `;` ->
`g_read_state` rejected state and `.bak` -> fresh state, uib2/uiterm lost. Fix: (1)
size-based fp in valid format, (2) defense in depth in `guard-lib.sh`: `g_state_set` and
`g_mark_run` sanitize every value, and `verdict_healthy` in `guard.sh` sanitizes the
run-fp before comparing with the state-fp - a module can never write invalid state again.

## 4. Creating/swapping the payload

```
sh guard/tools/splash-payload.sh <dir-with-ivfs>     # e.g. ../splash/out/ (the rendered videos)
```

- Recognizes `TranLogo.ivf`/`ExitLogo.ivf` (case-insensitive name), checks the IVF header
  (DKIF/VP80/800x480), copies into `cmu/modules/splash/payload/` and updates `MANIFEST.md5`.
  Rejects an invalid file (rc 1, payload unchanged).
- **Shipped in this repo**: the finished K3 render (`TranLogo.ivf` 506573 B, `ExitLogo.ivf`
  263557 B, md5 `90bbd0cb...` / `18ec44c7...`). See `splash/` for the render pipeline and
  previews. To use your own videos, re-render from your own stock dump (see
  `docs/SPLASH.md`) and run the tool above.
- Encoding (public sources): `ffmpeg -i in -vf scale=800:480 -c:v libvpx -b:v 1000k-2000k -an -f ivf out.ivf`
  - VP8, exactly 800x480, no audio, keep each file < ~2 MB. Wrong codec/resolution ->
  splashplayer decode crash -> `reset_board=no` saves the board (black screen during
  intro, boot continues).

## 5. Testing in the bb119 harness (host, never touches the CMU)

```
systemd-run --user --scope -p TasksMax=200 -p MemoryMax=2G -p RuntimeMaxSec=900 -- \
  timeout 900 sh guard/tests/run-bb119-tests.sh            # all scenarios
```

Scenarios (all green 2026-12-04 after the boot-verify fix; suite total **85 scenarios,
419 PASS / 0 FAIL**): `splash_mount`, `splash_header_bad`, `splash_one_missing`,
`splash_stick_off`, `splash_oemplus_off`, `splash_crashloop`, `splash_order`,
`splash_proccount`, `splash_verify_bad`, `splash_boot_no_md5` (boot phase must call
md5sum on an ivf **0** times), `splash_verify_mount_missing`, `fp_sanitize`, plus the
gate scenarios in [MOUNT-GATE.md](MOUNT-GATE.md).

## 6. Testing in the car (stationary; read-only checks first)

```bash
# 0. live check (read-only)
ls -la /jci/resources/*.ivf; md5sum /jci/resources/TranLogo.ivf /jci/resources/ExitLogo.ivf
for f in /jci/resources/*.ivf; do echo "== $f"; head -c 32 "$f" | od -A d -t x1z | head -2; done
mount | grep -i 'jci\|resources'; readlink -f /jci/resources
grep -n 'tranlogo\|exitlogo' /jci/sm/sm.conf
# 1. after rollout: status + log lines
sh /data_persist/oemplus/guard/guard-status.sh status        # splash: mode, fail, healthy, fp
sh /data_persist/oemplus/guard/guard-status.sh verify splash # MANIFEST.md5 + header (at arm)
tail -50 /data_persist/oemplus/guard/log/guard.log           # [splash] check OK / mount: TranLogo.ivf bind OK / verify OK / health OK @...s
tail -5  /data_persist/oemplus/guard/log/boots.log           # splash=mount@<t> (should be < ~22 s)
mount | grep resources                                       # bind mounts visible during boot
# 2. play manually (without mount; reset_board=no saves the board)
/usr/bin/splashplayer -q -t TEST_SURFACE -z 999 /tmp/mnt/sdb1/my.ivf
# 3. recovery: stick with SPLASH-OFF -> off-usb + 1 reboot (OEMPLUS-OFF works too)
# 4. back to factory: unmount or reboot (RAM-only), or disarm splash
```

Log during a real boot: splash mount time in `boots.log` vs the ~22.9 s tranlogo start -
margin should be >= ~4 s. At shutdown: check the ExitLogo bind survives until shutdown.

## 7. Open points

1. File-bind-mount under busybox 1.19 on the real relfs/ro rootfs was proven in the bb119
   harness via the mount stub and on-car for other files (`systemApp.js`, `*.so`), but the
   ivf file-bind itself was only verified live on 2026-12-04 (`mount | grep resources`
   showed both binds at 21 s).
2. Whether `/jci/resources` is its own dir in the ro rootfs or a symlink - bind works on
   both; verify live.
3. Shutdown unmount order vs exitlogo start - a bind holds the inode, so the file stays
   readable after the source fs unmounts; log it live.
4. Corrupt ivf during a real boot: `reset_board=no` + `exit_allowed=yes` + `retry_count=0`
   -> player exits, MMUI sees a normal exit, boot continues (expected: black intro).
5. Process budget: splash costs ~65 extra processes per boot (header check per ivf =
   dd+od in check; verify/fingerprint are stat-based now, no md5). Measured 125 for
   3 modules (baseline 60 for 2). Within the hook budget; measure in the car (`boots.log`).
