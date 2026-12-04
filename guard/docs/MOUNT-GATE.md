# MOUNT-GATE - `mount_gate=intro` (guard v2, 2026-12-04)

**Status:** built + bb119 harness green (gate scenarios 419/0 in the full suite).

## 1. Why no seconds deadline anymore

`mount_deadline_s` was a guessed number: the margin was 1-3 s (mount 20.7-23.1 s against
deadline 24 s). In a late-kit boot (2026-12-04: shim started at 26 s, guard t0 = 28.3 s)
`uib2` mounted at 33.5 s and the screen showed the **old** UI - the factory `systemApp.js`
was already loaded (around 29.5 s). Mounting too late under a running GUI gives an
unwanted mix (old home menu + B2 eco screens on missing B2 code) -> **too late = factory
UI for that drive**.

## 2. Chosen signal + live evidence

| candidate | present in the live `/var/run` listing? | mtime = uptime | verdict |
|---|---|---|---|
| `/var/run/tranlogo_ready_flag` | **no** | - | unusable |
| `/var/run/tranlogoend.pid` | **yes** | `00:00:26` -> **uptime 26 s** | **chosen** |

The CMU clock starts at boot at `00:00:00` (1970), so **mtime = uptime**.
`tranlogoend.pid` (mtime 26 s) appears **~1.5 s after** the tranlogo start (25.289 s
`Starting "tranlogo" on demand!`) at the start of the TranLogoEnd player (splashplayer #3
at 26.84 s in dmesg). `strings` on `svcjcinativeguictrl`/`libjciuiasystem.so` confirms:
that player writes `-p /var/run/tranlogoend.pid`, and MMUI stops it via
`kill -TERM $(cat /var/run/tranlogoend.pid)`; the pid file remains after boot, so the
signal is "intro started/has started", not "running now".

**Gate (0 forks, `[ -e ]` directly before the mount call):**

```
may_mount := NOT -e /var/run/tranlogoend.pid   AND   uptime <= mount_gate_max_s
```

- Normal boot: guard mounts around 20-23 s, the flag appears at ~26 s -> mount OK (same as
  now, but without a guessed number).
- Whole boot slow: the window shifts along (a seconds deadline would wrongly refuse here).
- Only the kit late (2026-12-04 case): tranlogo starts ~24 s, guard arrives at 28 s -> flag
  exists -> **refused**, correctly.
- Backstop: uptime > 45 s -> refuse (never mount on a long-running system).

## 3. Implementation

- `guard-lib.sh`: new `module.conf` keys `mount_gate` (whitelist: empty or `intro`, else
  parse error) and `mount_gate_max_s` (numeric, <= 6 chars, default 45). New function
  `g_mount_gate <mod>` (0 forks; sets `G_GATE_WHY`).
- `guard.sh` boot phase: the gate check sits **directly before the `run_mod mount` call**
  (after `run_mod check` and the claim-busy check) - for ALL modules with
  `mount_gate=intro` (splash, splashloop, uib2, uiterm). Refused = not mounted, counter
  **back** (NO fail++), `boots.log` gets `<mod>=gate`, log line
  `mount_gate=intro geweigerd (<why>)` -> translated: `mount_gate=intro refused (<why>)`.
  Without `mount_gate`: old `mount_deadline_s` behavior (backward compatible).
- `module.conf`: `mount_gate=intro` on **splash, splashloop, uib2, uiterm**.
  - `mount_gate_max_s=45` for **splash and splashloop**: their videos are covered by the
    tranlogo player once the intro starts; 45 s is only a backstop for a boot where the
    TranLogoEnd player never starts.
  - `mount_gate_max_s=30` for **uib2 and uiterm**: these mount over the GUI tree
    (`/jci/gui` resp. `systemApp.js`); if the TranLogoEnd player never starts in a boot,
    45 s is too generous - uib2 could still mount under a running GUI (which loads
    `systemApp.js` around 29.5 s), exactly the unwanted mix. 30 s covers "normal but slow
    boot" (guard mounts normally 20-23 s) and keeps the margin small.
- Robustness (W1): if `tranlogoend.pid` already exists at guard start AND uptime < 15 s
  (impossible in a fresh boot), `/var/run` is apparently persistent - the guard logs
  `gate: flag already present at start (persistent /var/run?)` and ignores the flag this
  boot (fall back to `mount_gate_max_s`), otherwise every boot would gate and show the
  factory UI.

## 4. dmesg backstop (late kit start)

The cause of the late kit start (2 of 6 boots, ~15 s extra before the hook) cannot be
determined from logs - there is no `dmesg` of such a boot. Therefore in the **shim**
(`cmu/shim/gui-early.sh`): if the shim starts at **uptime > 15 s** (normally 10-12 s; late
boot 26 s) AND the guard really starts (md5 OK), capture once:

```
dmesg > $G/log/late-<seq>.dmesg      # 1 fork
```

Max **3** files; on the 4th the oldest (lowest number) is removed. Counted via a glob loop
(0 forks), `rm` only on rotation. All `2>/dev/null` - the boot is never slowed or failed.
In the shim (not in guard.sh boot) because the guard t0 is normally already 16.8-18.9 s;
`> 15 s` in the shim is exactly the "late boot" signal.

## 5. Harness scenarios (bb119, `tests/harness/inner.sh` + registration in `tests/run-bb119-tests.sh`)

| scenario | test |
|---|---|
| `gate_open` | flag absent, uptime 12 <= 45 -> mount ALLOWED (splash), fail 0->1, `splash=mount@` in boots.log |
| `gate_closed` | flag present -> NOT mounted, no run marker, **fail back (0)**, `splash=gate` |
| `gate_max` | flag absent, uptime 50 > 45 -> not mounted, no fail++, `splash=gate` |
| `gate_stale` | W1: flag present at uptime 12 (< 15 s) -> flag ignored, mounted anyway (fall back to max) |
| `gate_uib2` | uib2 armed, flag absent, uptime 12 -> `/jci/gui` mounted; flag present -> not mounted, `uib2=gate`, no fail++ |
| `gate_uiterm` | uiterm armed, flag present -> systemApp.js NOT mounted, `uiterm=gate`, counter back |
| `gate_proven` | splash in mode **proven**, flag present -> not mounted, **short back**, `splash=gate` |
| `gate_between` | flag appears **between two modules** -> module 1 mounts, module 2 refused (`=gate`) |
| `gate_uib2_max30` | uib2, flag absent, uptime 35 > mount_gate_max_s=30 -> refused (`uib2=gate`) |
| `dmesg_late` | shim start 10 s -> no file; 4x start 20 s -> max 3 files; then 12 s -> no new file |

## 6. Mandatory read-only check BEFORE rollout (live, on the CMU, writes nothing)

`/var/run` must be volatile (tmpfs), otherwise `tranlogoend.pid` is already there at every
guard t0 and every boot would gate (fail-closed, but the product stalls). Rootfs is
`relfs ro`; `/var` is not in `/proc/mounts`, so `/var/run` is a symlink to `/tmp` (tmpfs)
or `/tmp/mnt/data` (relfs rw, persistent). Measure live, read-only:

```sh
mount | grep -E ' /var/run| /tmp '; ls -la /var/run
```

Expected: `/var/run -> /tmp` or a tmpfs mount on `/tmp`/`/var/run` - no relfs-rw mount on
`/var/run`. If it IS persistent: the W1 robustness in `g_mount_gate` covers it (flag
ignored at uptime < 15 s), but report it - then the gate is unusable as an "already
happened" signal and another signal is needed. The first live boot proves it too: a
`boots.log` with `<mod>=gate` and reason `tranlogoend.pid @<1x> s` at guard t0 < 25 s means
persistent -> roll back immediately.

## 7. Log live (next car session, read-only)

- `boots.log`: per boot `<mod>=mount@<cs>` vs mtime of `/var/run/tranlogoend.pid` (uptime)
  -> margin mount -> intro start.
- After a late boot + dmesg backstop: `ls -la /data_persist/oemplus/guard/log/late-*.dmesg`
  -> `grep -n 'usbserial\|usbhid\|usbmtp\|Mass Storage\|snd-usb-audio\|i2css\|USBOTG\|iap_ncm\|timed out\|error -' late-<n>.dmesg` (the lines shift after the culprit).
