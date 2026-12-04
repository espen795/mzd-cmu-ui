# ROLLOUT - installing guard v2 on the CMU (v74.00.324)

One stationary session, SSH to the CMU (`ssh -p 2222 cmu@<CMU_IP>`, see
[mzd-toolkit](https://github.com/espen795/mzd-toolkit)). Nothing is ever written to the
read-only rootfs. Every boot in the procedure takes >= 4 minutes (the health verdict falls
at 180 s; a shorter boot counts as a failure).

## 0. On the host: build the bundle

1. Put your own v74 dump in `stock/` (see `stock/README.md`) and build the overlay:
   `python3 tools/make_overlay.py` (verifies against `stock/v74/MD5SUMS.cmu` made on the CMU).
2. Copy the built overlay into the guard payload and regenerate the manifests:
   ```
   cp -a overlay/ guard/cmu/modules/uib2/payload/overlay/
   ( cd guard/cmu/modules/uib2 && md5sum mod.sh module.conf payload/overlay/* > MANIFEST.md5 )
   ( cd guard/cmu && md5sum guard-install.sh guard-lib.sh guard-preflight.sh guard-status.sh \
       guard-uninstall.sh guard.conf guard.sh shim/gui-early.sh \
       modules/*/MANIFEST.md5 modules/*/mod.sh modules/*/module.conf modules/*/payload/* > GUARD.md5 )
   ```
   (payload/overlay/ itself is never committed to git - it is built per user.)
   Build the Terminal payload from the same dump (stock file, not in git):
   `sh guard/tools/make-uiterm-payload.sh stock/v74/jci/gui/apps/system/js/systemApp.js`
3. Bundle: `tar -cf guard-cmu.tar cmu` + `find cmu -type f | sort | xargs md5sum > push.MD5SUMS`.
4. Run the harness first: `sh guard/tests/run-bb119-tests.sh` (bb119 chroot, all scenarios
   must pass, 0 FAIL) and `node guard/tests/b2-static-node-test.js`.

## 1. Preflight on the CMU (read-only)

```
mount | grep -E ' /var/run| /tmp '; ls -la /var/run | head
```
`/var/run` must be volatile (tmpfs via /tmp). If a persistent mount sits on `/var/run`,
STOP - the mount gate would misread its signal (see MOUNT-GATE.md section 6).

```
sh guard-preflight.sh        # read-only applet check, must exit 0
```

## 2. Push + install (all modules off)

```
# push dir, e.g. /data_persist/oemplus/guard-push/ containing cmu/
( cd /data_persist/oemplus/guard-push && md5sum -c push.MD5SUMS )
sh /data_persist/oemplus/guard-push/cmu/guard-install.sh /data_persist/oemplus/guard-push
sh /data_persist/oemplus/guard/guard-status.sh status
```
Install is atomic per file (stage -> md5 -> mv) and preserves state/log on upgrade.

## 3. Activate the shim (the only hook change)

```
G=/data_persist/oemplus/guard
cp $G/shim/gui-early.sh /data_persist/dev/gui/gui-early.sh.new
mv /data_persist/dev/gui/gui-early.sh /data_persist/dev/gui/gui-early.sh.stock
mv /data_persist/dev/gui/gui-early.sh.new /data_persist/dev/gui/gui-early.sh
reboot
```
The shim checks uptime <= 120 s + md5 of `guard.sh`/`guard-lib.sh` against `GUARD.md5`,
then starts `guard.sh boot` detached. Any mismatch = exit 0, fail-open (stock boot).

## 4. Arm modules one at a time, one boot each

```
sh $G/guard-status.sh arm splash once     # reboot; expect [splash] mount OK in log/boots.log
sh $G/guard-status.sh arm uib2 once       # reboot; expect [uib2] mount OK @ ~20-23 s
sh $G/guard-status.sh status              # modes, fingerprints, health
```
After a healthy boot (health at 180 s, Opera alive): `arm <mod> auto`.
`splashloop` defaults to off; only arm it after splash+uib2 are stable:
`arm splashloop once` -> reboot -> check the loop is replaced and the reversing camera
still works during boot -> `arm splashloop auto` after 5 healthy boots.

Expected boot log lines (`log/boots.log`): `splash=mount@<cs>`, `uib2=mount@<cs>`,
`splashloop=off|mount@<cs>`, and `boot-fase klaar @<cs>: ... fw=ok`.

## 5. Test in the car (stationary)

- B2 home appears at boot (auto mode); cold boot to Home 3x; start on radio/nav -> Home = B2.
- "Switch UI" item in Applications toggles B2 <-> stock at runtime (v2.3).
- Reversing camera (R -> image -> P) works, from B2 submenus too.
- Incoming call, popups, eco screens.
- K3 boot video: note that the factory loop logo (`newLoopLogo.ivf`, started ~5 s by init,
  z=1700) covers `TranLogo.ivf` (z=700) until the intro ends (~26 s) - the custom boot
  video is only visible if `splashloop` replaces the loop; otherwise only the shutdown
  video (ExitLogo) is visible. See MODULE-SPLASH.md / MODULE-SPLASHLOOP.md.
- Shutdown after >= 3 min uptime: K3 exit video plays.

## 6. Recovery

See [RECOVERY.md](RECOVERY.md). Sticks: UI-OFF / SPLASH-OFF / LOOP-OFF / TERM-OFF /
OEMPLUS-OFF. Full rollback: `guard-uninstall.sh` + reboot.
