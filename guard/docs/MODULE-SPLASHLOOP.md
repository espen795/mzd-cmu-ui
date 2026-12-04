# MODULE-SPLASHLOOP - guard v2 module `splashloop` (custom boot loop K3)

**Date:** 2026-12-04 - **Status:** built + bb119 harness green (79 scenarios, 381 PASS /
0 FAIL). Default **off** (`mod.splashloop.mode=off` at install). Host-only during development.

---

## 1. What the module does (loop swap)

The factory loop (`newLoopLogo.ivf` on `NEWLOOPLOGO_SURFACE`, z=1700, started by `/sbin/init`
at ~5.8 s) sits **above** TranLogo (z=700) and above Opera - that is why a custom TranLogo is
invisible at boot until the intro ends (~26 s). This module starts **its own `splashplayer`
with the same surface name, z-value and pid file as the factory**, with source
`payload/LoopK3.ivf`, and then stops the factory loop. Because MMUI stops the loop via
`kill -TERM $(cat /var/run/newlooplogo.pid)`, that stop command hits **our** player (same
pid file).

Order in `mount` (start ours first, stop the old one only after our first frame):

1. save the OEM pid from `/var/run/newlooplogo.pid`
2. start our own player: `taskset 2 /usr/bin/splashplayer -l -t NEWLOOPLOGO_SURFACE -z 1700 -p <pidfile> <payload>` with `XDG_RUNTIME_DIR=/tmp` (needed for Wayland+EGL init), **async** via `setsid ... &` - the boot is never blocked
3. wait until the pid file contains a **different** numeric pid than the OEM pid (our player started; max `loop_wait_s` = 2 s) - on the CMU additionally `pid_alive`
4. stop the factory loop: `kill -TERM <oem_pid>` (only after step 3, else black screen)
5. start the hard backstop `mod.sh watch_loop` in the background

**Backstop (watch_loop):** stops our own player once `/var/run/tranlogoend.pid` exists
(intro started - mtime 00:00:26 = uptime 26 s; the GUI transition is busy then and the
z=1700 loop must go - this is the soft handoff, NATGUICTRL then does its normal fade-out)
or at the latest at uptime `loop_max_s` (60 s, hard upper bound against a loop stuck above
the UI). Poll 0.5 s, own process, exits after the stop.

**F4 window:** only start if `uptime <= loop_start_max_s` (20 s) - in the window 22-29 s
the stock already runs 3 VPU instances at once (loop + tranlogo + tranlogoend); swapping
there gives decode errors (black). Too late = factory loop that boot, counter back
(no fail++).

## 2. module.conf

```
name=splashloop
usbkey=LOOP                   # stick files LOOP-OFF / LOOP-ON (same convention as SPLASH/UI/TERM)
order=3                       # BEFORE splash (5): as early as possible in the guard boot phase
claims=                       # empty: claims no mountpoint (starts a process, binds nothing)
maxfail=3  proven_n=3  proven_soak_s=0  maxshort=20
health_at=180
check_budget_ms=1500  mount_budget_ms=5000
mount_gate=intro  mount_gate_max_s=45     # same gate as splash: do not start if the intro already started
loop_player=/usr/bin/splashplayer
loop_args=-l -t NEWLOOPLOGO_SURFACE -z 1700 -p /var/run/newlooplogo.pid
loop_pidfile=/var/run/newlooplogo.pid
loop_stop_pidfile=/var/run/tranlogoend.pid
loop_max_s=60                 # hard backstop: uptime bound
loop_wait_s=2                 # max wait for our own first frame (pid swap)
loop_start_max_s=20           # F4: do not swap above 20 s uptime
loop_taskset=2                # same CPU affinity as factory (init_cmu)
```

- Sticks: `LOOP-OFF`/`LOOP-ON` via `usbkey=LOOP`; `OEMPLUS-OFF` also hits splashloop
  (`all`) and sets the kit marker `aa/DISABLE`.
- Counter/health/sticks: identical to the other modules. `health` = **Opera alive @180 s**
  (catches double surface registration crashing NATGUICTRL/compositor).
- `mount_gate=intro` (gate check directly before the player start): if the intro already
  started (`tranlogoend.pid` exists) the guard does not start the player - swapping too late
  under a running GUI is worse than the factory loop (same rule as splash/uib2/uiterm).
  `mount_gate_max_s=45` as backstop; the own hard bound `loop_start_max_s=20` (F4) stays
  leading inside the gate.

## 3. mod.sh phases

| phase | behavior |
|---|---|
| `check` | payload present + IVF header OK (DKIF/VP80/800x480; fps/frame-count bytes 17-24 free - LoopK3 is ~44 s, not the 5 s factory video) + player executable. Else rc1 -> nothing started, counter back |
| `mount` | F4 bound (uptime <= 20) -> start own player async -> wait for pid swap (<= 2 s) -> factory loop `kill -TERM` -> start `watch_loop` -> rc0 |
| `verify` | pid file contains a numeric pid (CMU: additionally `pid_alive`) -> rc0; else rc1 |
| `umount` | own player `kill -TERM` + stop watch_loop (back to factory) |
| `health <t>` | t >= 180 AND Opera alive -> rc0; <180 -> rc3; else rc1 |
| `fingerprint` | `loopk3:<size>` (e.g. `loopk3:1108498`) - size-based, **no md5 of the 1.1 MB ivf** in the boot budget; valid state format `[a-z0-9._+:-]`, <= 64 chars |
| `watch_loop` | backstop: stop own player on `tranlogoend.pid` (soft) or uptime >= `loop_max_s` (hard); poll 0.5 s; bounded in the harness (5 polls) |

**Payload:** `payload/LoopK3.ivf` = copy of `splash/out/LoopK3.ivf` (md5 `e0b03b3d...`,
1108498 bytes, IVF/VP80/800x480, 30 fps). Header check identical to splash
(`dd bs=1 count=16 | od -A n -t u1`: bytes 1-4 DKIF, 9-12 VP80, 13-16 LE 800x480).

**Integrity:** `MANIFEST.md5` (mod.sh + module.conf + payload/LoopK3.ivf) - only at
`guard-install.sh` / `guard-status.sh arm|verify`, never every boot.

## 4. Chosen defaults + live TODO's

| default | value | source | live TODO |
|---|---|---|---|
| `loop_args` | `-l -t NEWLOOPLOGO_SURFACE -z 1700 -p /var/run/newlooplogo.pid` | `strings /sbin/init_cmu` (init table) | confirm real factory args with `ps | grep splashplayer` right after boot |
| `loop_pidfile` | `/var/run/newlooplogo.pid` | MMUI `uiaSystem_Stop_NewLoopLogo` -> `kill -TERM $(cat ...)` | does MMUI also stop our player (pid file gone before backstop)? |
| `loop_stop_pidfile` | `/var/run/tranlogoend.pid` | mtime 00:00:26 = uptime 26 s, right after tranlogo start 25.289 s | margin tranlogo-start -> GUI over >= 10 boots |
| `loop_taskset` | 2 | init_cmu table (`taskset 2 ...`) | visible in cmdline? |
| `loop_max_s` | 60 | hard backstop (stop by 75 s at the latest; 60 = margin) | backstop never needed in 5 boots |
| `XDG_RUNTIME_DIR=/tmp` | hardcoded default | required live (Wayland+EGL init) | - |
| surface/z | NEWLOOPLOGO_SURFACE / 1700 | init table; z-order 1700 > 800 > 700 | **hard gate:** reversing camera during boot must win (same surface name -> existing ShowCamera logic) |

## 5. Harness scenarios (bb119)

Suite only via (mandatory):

```
systemd-run --user --scope -p TasksMax=200 -p MemoryMax=2G -p RuntimeMaxSec=900 -- \
  timeout 900 sh guard/tests/run-bb119-tests.sh            # all scenarios
```

Result 2026-12-04: **85 scenarios OK, 419 PASS / 0 FAIL** (exit 0). The 11 splashloop ones:
`splashloop_start`, `splashloop_no_payload`, `splashloop_header_bad`,
`splashloop_watch_tranlogoend`, `splashloop_watch_maxs`, `splashloop_late_skip`,
`splashloop_stick_off`, `splashloop_oemplus_off`, `splashloop_crashloop`,
`splashloop_order`, `splashloop_proccount` (4 armed modules = 155 processes < 200,
measured in a pid namespace).

Harness adaptations: `tests/harness/build_root.sh` copies the module and places a
`splashplayer` stub at `/usr/bin/splashplayer` (logs to `/flags/splashplayer.calls`, writes
`$$` on `-p`); `inner.sh` has `mk_oem_lus`/`mk_mypid_fake`/`kill_loop_now` helpers (the stub
runs in its own pid namespace, so "process alive/stopped" = fake-proc in `/fakeproc`).

## 6. On-car autotest (P1-P4, stationary; each step separately approved)

Read-only first (P0):

```sh
ssh -p 2222 cmu@<CMU_IP> 'ps | grep [s]plashplayer'        # real factory args
ssh -p 2222 cmu@<CMU_IP> 'dmesg | grep splashplayer'        # 3 starts ~5.8 / 25.4 / 26.8 s
ssh -p 2222 cmu@<CMU_IP> 'ls -le /var/run/ | grep -i logo' # newlooplogo.pid / tranlogoend.pid
```

P1 (after boot, manual, no guard) - confirms the surface route + loop_args:

```sh
ssh -p 2222 cmu@<CMU_IP> 'XDG_RUNTIME_DIR=/tmp taskset 2 /usr/bin/splashplayer -l -t NEWLOOPLOGO_SURFACE -z 1700 -p /var/run/newlooplogo.pid /jci/resources/LoopLogo.ivf &'
# then a screen switch (App pressed) -> video over the UI?
ssh -p 2222 cmu@<CMU_IP> 'kill -TERM $(cat /var/run/newlooplogo.pid); rm -f /var/run/newlooplogo.pid'
# passes if: image over UI + after kill UI/touch normal again + RSS noted
```

P2 (`once` boot, factory content as source - nothing visibly different):

```sh
cp /jci/resources/LoopLogo.ivf /data_persist/oemplus/guard/modules/splashloop/payload/LoopK3.ivf
sh /data_persist/oemplus/guard/guard-status.sh arm splashloop once
# reboot; then:
tail -50 /data_persist/oemplus/guard/log/guard.log | grep splashloop   # mount OK, factory loop stopped, watch_loop
ls -le /var/run/newlooplogo.pid                                       # pid file = our player
# passes if: no flash on the swap, MMUI stops our player itself (pid gone before backstop),
# no extra reset, guard-status shows healthy
```

P3 (same boot setup, reverse into it) - **hard gate**: camera image appears as factory.
If this fails the loop swap is dropped.

P4 (`once`, real K3 loop):

```sh
sh /data_persist/oemplus/guard/guard-status.sh arm splashloop once    # payload = LoopK3.ivf (shipped)
# 3 boots: chrome -> K3 loop -> UI (soft handoff at tranlogoend.pid)
tail -5 /data_persist/oemplus/guard/log/boots.log                     # splashloop=mount@<cs> (< 22 s)
sh /data_persist/oemplus/guard/guard-status.sh status                 # healthy/proven after 3 boots
```

Rollback: `guard-status.sh disarm splashloop`, recovery stick `LOOP-OFF` (or
`OEMPLUS-OFF`), reboot = factory (RAM-only).

## 7. Open points

1. Live TODO's see section 4 - loop_args/pidfile/z/taskset from `strings init_cmu`;
   confirm live with `ps` and P1/P2.
2. **F1 (MMUI stops our player):** assumed pid-file mechanism; P2 proves it (pid gone
   before backstop). If not: the `loop_max_s`/tranlogoend.pid backstop still stops the loop
   (max 60 s loop over the UI).
3. **Harness limit:** the splashplayer stub runs in its own pid namespace, so `pid_alive`
   of our own player cannot be seen by mod.sh in the harness - there mod.sh relies on the
   pid file only (guarded by `G_HARNESS`). On the CMU `G_HARNESS` is empty and `pid_alive`
   counts too.
4. **Process budget:** 4 modules = 155 processes (measured, < 200); the async player +
   watch_loop cost only the start (setsid &) in the boot phase, not the waiting.
5. The `splash` module TranLogo stays as R0 fallback content; after the loop swap has been
   clean for >= 20 boots it can be dropped from splash's claims.
