# RECOVERY - getting back to stock

Read this before installing. Every guard action is RAM-only (bind mounts / processes on
`/data_persist` and tmpfs); **a reboot with all modules disarmed or uninstalled is always
factory stock**.

## 1. In the car, no SSH: USB sticks

Empty files on a FAT32 stick, plugged in during boot (recognized within ~5 s, one boot):

| stick file | effect next boot |
|---|---|
| `UI-OFF.txt` | stock UI (B2 overlay not mounted) |
| `UI-ON.txt` | B2 re-enabled (if armed) |
| `SPLASH-OFF.txt` | factory boot/shutdown videos |
| `LOOP-OFF.txt` | factory boot loop |
| `TERM-OFF.txt` | no Terminal item |
| `OEMPLUS-OFF.txt` | ALL modules off for that boot |

A stick never turns something on that was off; it only overrides for one boot.

## 2. Over SSH

```
sh /data_persist/oemplus/guard/guard-status.sh status          # what is armed/mounted
sh /data_persist/oemplus/guard/guard-status.sh disarm uib2     # one module off (reboot)
sh /data_persist/oemplus/guard/guard-status.sh disarm all      # everything off (reboot)
touch /data_persist/oemplus/guard/state/OFF                    # same, flag file
sh /data_persist/oemplus/guard/guard-status.sh log             # guard log
sh /data_persist/oemplus/guard/guard-status.sh boots           # per-boot mount/gate lines
```

If the UI is broken but SSH works, disarm the suspect module and `reboot`.

## 3. Full uninstall (back to pre-guard state)

```
sh /data_persist/oemplus/guard/guard-uninstall.sh    # disarm all + restore stock gui-early.sh
reboot
```

The uninstall swaps the shim back atomically (`gui-early.sh.stock` -> `gui-early.sh`,
the shim is kept as `gui-early.sh.guardv2`). Nothing in the rootfs is touched.
`sh guard-uninstall.sh --purge` additionally deletes `/data_persist/oemplus/guard/`
(asks for confirmation; removes state + logs).

## 4. If the screen stays black / boot loops

- The guard fails open: a module that cannot verify is not mounted; after `maxfail`
  (3) failed boots a module goes `off-auto` by itself.
- Boot with `OEMPLUS-OFF.txt` on a stick = guaranteed stock boot.
- Last resort: serial console or SSH from [mzd-toolkit](https://github.com/espen795/mzd-toolkit),
  then `guard-uninstall.sh` (section 3) or delete `/data_persist/oemplus/guard/state/OFF`
  blockers and disarm.

## 5. Crash-loop rules (automatic)

- `once`: next boot stock.
- `trial`: after 2 failed boots -> `off-auto`.
- `proven`: after 20 short boots -> back to `trial`.
- Mount gate: if the boot intro already started (`/var/run/tranlogoend.pid` present) the
  module is not mounted that boot (logged as `<mod>=gate` in `boots.log`) - no fail counted.
  See [MOUNT-GATE.md](MOUNT-GATE.md).
