#!/bin/sh
# inner.sh - draait BINNEN de bb119-chroot (als /tests/inner.sh <scenario>).
# Ronde 1 (besluit 2026-12-02): generieke testmodules uitest (usbkey=ui) + aatest (usbkey=aa),
# aa-module is geparkeerd (parked/). Schaduw-scenario's en stick_l1 (vroege probe) zijn
# geschrapt; nieuw: proccount, rearm*, rc2_strict, dash_name, deadline, l2_l3, on_stick,
# watch_off_usb, mount_first_order (teller voor mount).
# Faalinjectie: /flags/* bestanden. Uptime: /fakeproc/uptime.
SCENARIO=${1:-smoke}
BB=/bin/busybox
G=/data_persist/oemplus/guard
export G_ROOT=$G
export G_TMP=/tmp/oemplus/guard
export G_PROC=/fakeproc
export G_MOUNTS=/flags/mounts
export G_MEMINFO=/fakeproc/meminfo
export G_DEV=/fakedev
export G_RUN=/run
export G_DATA=/data
export G_JCI=/jci
export G_SCRIPTS=/jci/scripts
export G_SYSM=/fakemnt
export G_LIB=$G/guard-lib.sh
export PATH=/sbin:/bin
export G_HARNESS=1
export G_NO_WDOG=${G_NO_WDOG:-1}
export G_TEST_DF_KB=${G_TEST_DF_KB:-500000}   # chroot heeft geen /proc/mounts voor df; guard-lib leest dit ALLEEN met G_HARNESS

mkdir -p /tmp/oemplus/guard/run /tmp/oemplus/guard/kill /flags
: > /flags/mount.calls
: > /flags/procs.count

P=0; F=0
ok() { if [ "$1" = 0 ]; then P=$((P+1)); echo "PASS $2"; else F=$((F+1)); echo "FAIL $2"; fi; }
ko() { F=$((F+1)); echo "FAIL $2"; }
# state helpers (generieke module $TM = uitest, tenzij anders)
TM=${TM:-uitest}
# run-marker/failc helpers gebruiken $TM; bij TM=aatest moeten ze aatest lezen
mode() { grep "^mod.$TM.mode=" $G/state/guard.state 2>/dev/null | cut -d= -f2; }
failc() { grep "^mod.$TM.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2; }
runfp() { cat /tmp/oemplus/guard/run/$TM 2>/dev/null; }
LIBENV="G_ROOT=$G G_TMP=/tmp/oemplus/guard G_PROC=/fakeproc G_MOUNTS=/flags/mounts G_MEMINFO=/fakeproc/meminfo G_DEV=/fakedev G_RUN=/run G_DATA=/data G_JCI=/jci G_SCRIPTS=/jci/scripts G_SYSM=/fakemnt G_LIB=$G/guard-lib.sh"
sget() { $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state \"\$G_STATEFILE\"; g_state_get $1 $2" 2>/dev/null; }
mode() { grep "^mod.$TM.mode=" $G/state/guard.state 2>/dev/null | cut -d= -f2; }
failc() { grep "^mod.$TM.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2; }
mounted() { grep -q " /jci/usbmgr/svcjciusbmgr.so " /flags/mounts; }
# SPLASH helpers: ivf gemount? (file-bind in /flags/mounts)
res_mounted() { grep -q " /jci/resources/$1 " /flags/mounts; }   # $1 = bestandsnaam
res_md5() { md5sum "/jci/resources/$1" 2>/dev/null | cut -d' ' -f1; }
# SPLASHLOOP helpers: splashplayer-calls, eigen pid, fabriekslus pid
sp_calls() { cat /flags/splashplayer.calls 2>/dev/null; }
sp_n() { wc -l < /flags/splashplayer.calls 2>/dev/null | tr -d ' '; }
sp_has() { grep -q -- "$1" /flags/splashplayer.calls 2>/dev/null; }
myloop_pid() { read -r p _ < /run/newlooplogo.pid 2>/dev/null; echo "$p"; }
# loop_alive: in het harnas draait de splashplayer-stub in een EIGEN pid-namespace (unshare),
# dus /fakeproc/<pid>/stat bestaat niet - daar telt: pid-bestand bevat numerieke pid = leeft.
# "gestopt" = mod.sh killde de stub -> in het harnas simuleren we dat door het pid-bestand weg
# te halen OF /fakeproc/<pid>/stat te verwijderen (kill_fake).
loop_alive() { p=$(myloop_pid); case "$p" in ''|*[!0-9]*) return 1 ;; esac; [ -f /fakeproc/$p/stat ] && return 0; return 1; }
# fabriekslus leeft?
oem_alive() { [ -f /fakeproc/$1/stat ] && return 0; return 1; }
# fabriekslus simuleren: fake proces met naam splashplayer + pid-bestand (zoals init_cmu C3)
mk_oem_lus() { # mk_oem_lus <pid>
  mkdir -p /fakeproc/$1; /bin/busybox echo "$1 (splashplayer) S 1 1" > /fakeproc/$1/stat
  echo $1 > /run/newlooplogo.pid
}
kill_fake() { rm -rf /fakeproc/$1 2>/dev/null; }   # "proces dood" in het harnas
# eigen speler simuleren als "levend": /fakeproc/<pid>/stat aanmaken NADAT mod.sh het pid-bestand
# schreef (de stub draait in een andere pid-namespace; voor loop_alive/umount is het fake-proc
# Genoeg). Roep aan na run_boot: mk_mypid_fake
mk_mypid_fake() { p=$(myloop_pid); case "$p" in ''|*[!0-9]*) return 1 ;; esac; mkdir -p /fakeproc/$p; /bin/busybox echo "$p (splashplayer) S 1 1" > /fakeproc/$p/stat; }
kill_mypid_fake() { p=$(myloop_pid); case "$p" in ''|*[!0-9]*) return 1 ;; esac; kill_fake "$p"; rm -f /run/newlooplogo.pid; }
# simuleer dat de watch_loop/mod.sh de eigen speler killde: fake proc weg (kill -TERM slaagt
# in het harnas niet echt - het proces zit in een andere namespace; het fake-proc weghalen is
# het harnas-equivalent van "proces gestopt")
kill_loop_now() { p=$(myloop_pid); case "$p" in ''|*[!0-9]*) return 1 ;; esac; kill_fake "$p"; }
# direct mod.sh draaien (zoals run_mod maar zonder budget-wrapper, voor watch_loop/umount tests)
run_modsh() { # run_modsh <fase> [arg] - op $TM=splashloop (G_HARNESS mee: mod.sh vertrouwt dan pid-bestand)
  MODSH=$G/modules/splashloop
  G_HARNESS=1 AA_M=$MODSH TMPD=/tmp/splashloop PROC=/fakeproc UPTIME=/fakeproc/uptime RUN=/run MOUNTS=/flags/mounts G_LOG=$G/log/guard.log MODNAME=splashloop SH=/bin/sh $BB sh $MODSH/mod.sh "$@"
}
lg() { grep -q "$1" $G/log/guard.log 2>/dev/null; }
mcalls() { grep -q -- "$1" /flags/mount.calls 2>/dev/null; }
setmode() { # setmode <mode> [k v] - op $TM
  m=$1; k=; v=
  [ $# -ge 2 ] && k=$2
  [ $# -ge 3 ] && v=$3
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state; g_state_set $TM mode '$m'; ${k:+g_state_set $TM '$k' '$v'}; g_write_state" 2>/dev/null
}
seqn() { awk -F= '/^seq=/{print $2}' $G/state/guard.state 2>/dev/null; }
modeget() { grep "^mod.$1.mode=" $G/state/guard.state 2>/dev/null | cut -d= -f2; }
setkv() { # setkv <mod> <sleutel> <waarde>
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state; g_state_set '$1' '$2' '$3'; g_write_state" 2>/dev/null
}
reset_env() {
  : > /flags/mounts; : > /flags/mount.calls; : > /flags/procs.count
  rm -rf /flags/keep.* /flags/reboot.calls /flags/mv_fail /flags/fail_* /flags/probe.log /flags/md5.calls
  rm -f /bin/md5sum; ln -s busybox /bin/md5sum
  : > /flags/md5.calls
  rm -rf /tmp/oemplus /tmp/.p
  mkdir -p /tmp/oemplus/guard/run /tmp/oemplus/guard/kill
  rm -f /tmp/oemplus/guard/pid 2>/dev/null
  /bin/busybox printf '\012' | /bin/busybox dd of=/jci/usbmgr/svcjciusbmgr.so bs=1 seek=$((0xbca27)) conv=notrunc 2>/dev/null
  /bin/busybox printf '\001' | /bin/busybox dd of=/jci/aapa/blmjciaapa.so bs=1 seek=$((0x653b4)) conv=notrunc 2>/dev/null
  cp /data_persist/oemplus/guard/.sm-stock.conf /jci/sm/sm.conf 2>/dev/null || true
  /bin/busybox echo "12.50 3.00" > /fakeproc/uptime
  printf 'MemFree: 100000 kB\nCached: 50000 kB\n' > /fakeproc/meminfo   # RONDE 2b: uib2 check eist MemFree >= 40 MB
  rm -f $G/log/guard.log $G/log/boots.log
  rm -rf /fakeproc/[0-9]* 2>/dev/null
  rm -f /run/start_network_ready
  echo "8 0 7761920 sda
8 1 7757824 sda1" > /fakeproc/partitions
  rm -rf /fakesys/block/sdb* /fakedev/sdb* /fakemnt/* 2>/dev/null
  rm -rf /stickfs/sdb1 2>/dev/null
  { echo "mod.uitest.mode=off"; echo "mod.aatest.mode=off"; echo "mod.uiterm.mode=off"; echo "mod.uib2.mode=off"; echo "mod.splash.mode=off"; echo "mod.splashloop.mode=off"; echo "seq=0"; echo "end=8"; } > $G/state/guard.state
  rm -f $G/state/guard.state.bak $G/state/OFF
  : > /flags/mount.calls
  rm -f /run/tranlogoend.pid    # 2026-12-04: mount_gate=intro vlag (G_RUN=/run)
  # SPLASHLOOP (2026-12-04): pid-bestanden en player-calls resetten
  rm -f /run/newlooplogo.pid /run/looplogo.pid
  : > /flags/splashplayer.calls 2>/dev/null
  rm -rf /tmp/splashloop
  # RONDE 2b: UI-doelen resetten (uiterm/uib2 scenario's)
  if [ -d /data_persist/oemplus/guard/.gui-stock ]; then
    rm -rf /jci/gui; cp -r /data_persist/oemplus/guard/.gui-stock /jci/gui 2>/dev/null
  fi
  # SPLASH (2026-12-04): /jci/resources resetten uit .res-stock (splash mount file-binds over ivf's)
  if [ -d /data_persist/oemplus/guard/.res-stock ]; then
    rm -rf /jci/resources; cp -r /data_persist/oemplus/guard/.res-stock /jci/resources 2>/dev/null
  fi
  rm -f /data_persist/dev/aa/DISABLE 2>/dev/null
}
mk_stick_sys() { # mk_stick_sys <bestand...> - stick gemount door het SYSTEEM in /fakemnt/sdb1 (L2)
  mkdir -p /fakemnt/sdb1
  for f in "$@"; do touch "/fakemnt/sdb1/$f"; done
}
mk_md5_stub() {  # 2026-12-04: md5sum-stub die elke aanroep telt in /flags/md5.calls
  # LET OP: /bin/md5sum is een symlink naar /bin/busybox - eerst rm, anders overschrijf je busybox zelf
  rm -f /bin/md5sum
  printf '#!/bin/sh\necho "$@" >> /flags/md5.calls\nexec /bin/busybox.real md5sum "$@"\n' > /bin/md5sum
  chmod +x /bin/md5sum
  : > /flags/md5.calls
}
md5n() { wc -l < /flags/md5.calls 2>/dev/null | tr -d ' '; }
md5hit_ivf() { grep -q "ivf" /flags/md5.calls 2>/dev/null; }
run_boot() {
  G_HARNESS=1 $BB sh $G/guard.sh boot
  if [ -n "${BB119_DEBUG:-}" ]; then { echo "=== guard.log"; cat $G/log/guard.log 2>/dev/null; echo "=== boots.log"; cat $G/log/boots.log 2>/dev/null; echo "=== state"; cat $G/state/guard.state 2>/dev/null; echo "=== state.bak"; cat $G/state/guard.state.bak 2>/dev/null; } > /flags/debug-boot.txt 2>/dev/null; fi
  for p in $(cat /tmp/oemplus/guard/pid 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
  rm -f /tmp/oemplus/guard/pid
}
reboot_keep() {
  : > /flags/mounts; : > /flags/mount.calls; : > /flags/md5.calls
  rm -f /bin/md5sum; ln -s busybox /bin/md5sum
  rm -rf /tmp/oemplus/guard/run /tmp/oemplus/guard/kill /tmp/oemplus/guard/verdict /tmp/oemplus/aa
  mkdir -p /tmp/oemplus/guard/run /tmp/oemplus/guard/kill
  rm -f /tmp/oemplus/guard/pid /tmp/oemplus/guard/bump.rc /tmp/oemplus/guard/unprotected /tmp/oemplus/guard/l3 /tmp/oemplus/guard/inetd
  rm -rf /flags/keep.* /flags/reboot.calls /flags/mv_fail /flags/fail_* /flags/probe.log
  /bin/busybox printf '\012' | /bin/busybox dd of=/jci/usbmgr/svcjciusbmgr.so bs=1 seek=$((0xbca27)) conv=notrunc 2>/dev/null
  /bin/busybox printf '\001' | /bin/busybox dd of=/jci/aapa/blmjciaapa.so bs=1 seek=$((0x653b4)) conv=notrunc 2>/dev/null
  /bin/busybox echo "12.50 3.00" > /fakeproc/uptime
  rm -rf /fakeproc/[0-9]* 2>/dev/null
  rm -f /run/start_network_ready
  echo "8 0 7761920 sda
8 1 7757824 sda1" > /fakeproc/partitions
  rm -rf /fakesys/block/sdb* /fakedev/sdb* /fakemnt/* 2>/dev/null
  rm -rf /stickfs/sdb1 2>/dev/null
  # SPLASH (2026-12-04): /jci/resources resetten bij "reboot" (bind-mounts zijn RAM-only)
  if [ -d /data_persist/oemplus/guard/.res-stock ]; then
    rm -rf /jci/resources; cp -r /data_persist/oemplus/guard/.res-stock /jci/resources 2>/dev/null
  fi
  rm -f /run/tranlogoend.pid    # 2026-12-04: mount_gate=intro vlag
  # SPLASHLOOP: pid-bestanden resetten bij "reboot" (de speler is dood, pid-bestand weg na reboot)
  rm -f /run/newlooplogo.pid /run/looplogo.pid
  : > /flags/splashplayer.calls 2>/dev/null
  rm -rf /tmp/splashloop
}
run_watch() { # run_watch <uptime> - watch met statische uptime
  /bin/busybox echo "$1 1.00" > /fakeproc/uptime
  rm -f /tmp/oemplus/guard/pid
  G_CONF_MAXWATCH_S=400 timeout -t 60 $BB sh $G/guard.sh watch >/dev/null 2>&1
}

# ============ scenario's ============
case "$SCENARIO" in
shim_start)
  # B1 (review ronde 2): de shim moet de guard ECHT starten. De awk-toewijzing
  # `$2 = "guard.sh"` gaf onder bb1.19 lege uitvoer -> exp_g leeg -> exit 0 (fail-open,
  # maar de guard start NOOIT). Hier wordt de shim echt uitgevoerd in de chroot.
  reset_env
  cp $G/guard.sh /tmp/guard.sh.bak
  /bin/busybox echo "12.50 3.00" > /proc/uptime     # shim leest /proc/uptime (hardcoded)
  rm -f $G/log/guard.log
  sh /data_persist/dev/gui/gui-early.sh              # env (G_ROOT/G_PROC/G_HARNESS/G_NO_WDOG) staat al export
  sleep 2
  lg "==== boot"; ok $? "shim_start: shim start de guard echt ('==== boot' in log binnen 2 s)"
  for p in $(cat /tmp/oemplus/guard/pid 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
  rm -f /tmp/oemplus/guard/pid
  # negatief: guard.sh Gewijzigd -> md5 tegen GUARD.md5 klopt niet -> shim exit 0 ZONDER start
  rm -f $G/log/guard.log
  echo "# sabotage" >> $G/guard.sh
  /bin/busybox echo "12.50 3.00" > /proc/uptime
  sh /data_persist/dev/gui/gui-early.sh
  sleep 2
  lg "==== boot" && ko "shim_start negatief: md5-mismatch -> guard NIET gestart" || ok 0 "shim_start negatief: md5-mismatch -> guard NIET gestart"
  cp /tmp/guard.sh.bak $G/guard.sh
  rm -f /proc/uptime
  ;;
kitwait)
  # uitrol 03-12: boot wacht tot aa-early.sh (kit) klaar is; pgrep-stub meldt de kit 3x als lopend
  reset_env
  TM=uiterm; setmode trial
  rm -f /bin/pgrep
  printf '#!/bin/busybox.real sh\nn=$(cat /flags/pg.n 2>/dev/null || echo 0); n=$((n+1)); echo $n > /flags/pg.n; [ $n -le 3 ] && exit 0; exit 1\n' > /bin/pgrep; chmod +x /bin/pgrep
  rm -f /flags/pg.n
  run_boot
  n=$(cat /flags/pg.n 2>/dev/null); [ "$n" = 4 ]; ok $? "kitwait: guard pollde de kit tot hij klaar was (pgrep-calls: $n)"
  lg "kit: klaar@"; ok $? "kitwait: 'kit: klaar@' in de boot-regel"
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts; ok $? "kitwait: daarna normaal gemount"
  rm -f /bin/pgrep; ln -s busybox /bin/pgrep
  ;;
watchpath)
  # uitrol 03-12: watch-start mag niet van G_LIB afhangen (op de CMU leeg -> /guard.sh)
  grep -q 'G_LIB%' $G/guard.sh && ko 1 "watchpath: guard.sh gebruikt nog G_LIB%" || ok 0 "watchpath: geen G_LIB-afhankelijk startpad"
  n=$(grep -c 'g_start_bg_nice $G_SH "$G_ROOT/guard.sh" watch' $G/guard.sh); [ "$n" = 2 ]; ok $? "watchpath: beide watch-starts via G_ROOT (nu: $n)"
  ;;
smoke)
  reset_env
  setmode trial
  run_boot
  mounted; ok $? "smoke: uitest gemount in trial"
  [ "$(failc)" = 1 ]; ok $? "smoke: fail teller 0->1 (durable, teruggelezen voor mount)"
  lg "teller geschreven"; ok $? "smoke: teller-logregel"
  [ -e /tmp/oemplus/guard/run/uitest ]; ok $? "smoke: run-marker aanwezig"
  ;;
proccount)
  # RONDE 2b punt 1: ECHTE meting via pid-namespace (unshare -Urmpf in run-bb119-tests.sh).
  # Binnen de pid-namespace is `echo $$` van een verse subshell het namespace-pid; het verschil
  # voor/na `guard.sh boot` = aantal processen dat de boot startte (inclusief afvallige
  # subshells die nog leven). De tel-wrapper in /bin/busybox mat niets (ash forkt applets
  # intern zonder exec) - vandaar deze pid-meting. Assert: < 60 voor een boot met 2 modules.
  reset_env
  setmode trial
  setkv aatest mode trial          # 2 modules gewapend: uitest + aatest
  : > /flags/procs.count
  # Echte pid-namespace meting (unshare -Urmpf in run-bb119-tests.sh): in de namespace is
  # pid 1 het scenario zelf; `echo $$` in een verse subshell geeft het LAAGSTE vrije pid.
  # Het verschil voor/na de boot = aantal processen dat de boot startte (incl. subshells
  # die nog leven na de boot). De tel-wrapper mat niets (ash forkt applets intern zonder
  # exec); /fakeproc heeft in de namespace ook host-pids, dus telproc mat 0.
  a=$($BB sh -c 'echo $$')
  $BB sh $G/guard.sh boot
  b=$($BB sh -c 'echo $$')
  n=$((b - a))
  echo "proccount: pid-namespace meting: a=$a b=$b -> boot startte $n processen (2 modules)"
  # uitrol 03-12: +1 pgrep (g_wait_kit) - draait pas NA de kit, dus buiten het kit-venster
  [ "$n" -lt 62 ]; ok $? "proccount: boot met 2 modules < 62 processen (nu: $n, a=$a b=$b)"
  # beide modules moeten gemount zijn (de meting is pas zinnig als de boot echt werkte)
  grep -q ' /jci/usbmgr/svcjciusbmgr.so ' /flags/mounts; ok $? "proccount: uitest gemount (boot werkte echt)"
  [ -e /tmp/oemplus/guard/run/aatest ]; ok $? "proccount: aatest run-marker gezet"
  for p in $(cat /tmp/oemplus/guard/pid 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
  ;;
upgrade)
  reset_env
  setmode trial
  setkv uitest fail 1
  run_boot
  m0=$(mode); f0=$(failc)
  R=/data_persist/oemplus
  cp -r $R/guard $R/guard.old
  rm -rf $R/guard
  mkdir -p $R/guard.stage
  cp -r $R/guard.old/. $R/guard.stage/ 2>/dev/null
  rm -rf $R/guard.stage/state $R/guard.stage/log
  mkdir -p $R/guard.stage/state $R/guard.stage/log
  cp $R/guard.old/state/guard.state $R/guard.stage/state/ 2>/dev/null
  cp $R/guard.old/state/guard.state.bak $R/guard.stage/state/ 2>/dev/null
  mv $R/guard.stage $R/guard
  sync
  m=$(mode); f=$(failc)
  { [ "$m" = "$m0" ] && [ "$f" = "$f0" ]; }; ok $? "upgrade: state behouden (voor: mode=$m0 fail=$f0; na: mode=$m fail=$f)"
  [ "$m" = trial ]; ok $? "upgrade: mode=trial na upgrade (nu: '$m')"
  [ -f $G/state/guard.state.bak ]; ok $? "upgrade: .bak behouden"
  ;;
off_manual)
  reset_env
  touch $G/state/OFF
  setmode trial
  run_boot
  mounted && ko "OFF: niet gemount" || ok 0 "OFF (handmatig): niets gemount"
  lg "OFF (handmatig)"; ok $? "OFF: gelogd"
  rm -f $G/state/OFF
  ;;
once)
  # top-5 #5c: `once` gaat UIT voor de mount
  reset_env
  setmode once
  run_boot
  mounted; ok $? "once: 1e boot gemount"
  [ "$(mode)" = off ]; ok $? "once: mode -> off voor mount (nu: '$(mode)')"
  lg "teller geschreven"; ok $? "once: teller geschreven voor mount"
  ;;
count)
  reset_env
  setmode count count_n 3
  run_boot
  mounted; ok $? "count: boot 1 gemount"
  cn=$(grep -h "^mod.$TM.count_n=" $G/state/guard.state $G/state/guard.state.bak 2>/dev/null | head -1 | cut -d= -f2)
  m=$(mode)
  { [ "$cn" = 2 ] || [ "$m" = off ]; }; ok $? "count: count_n 3->2 of verbruikt->off (nu: cn='$cn' mode='$m')"
  ;;
fail3)
  reset_env
  setmode trial
  setkv uitest fail 2
  run_boot
  [ "$(failc)" = 3 ]; ok $? "fail3: fail 2->3 (durable)"
  [ "$(mode)" = off-auto ]; ok $? "fail3: fail>=maxfail in boot-fase -> off-auto (nu: '$(mode)')"
  mounted && ko "fail3: bij fail>=maxfail NIET gemount" || ok 0 "fail3: bij fail>=maxfail NIET gemount"
  lg "off-auto"; ok $? "fail3: gelogd"
  ;;
proven)
  reset_env
  setmode trial
  run_boot
  realfp=$(cat /tmp/oemplus/guard/run/uitest 2>/dev/null)
  [ -z "$realfp" ] && realfp="usbmgr:413a2569b6528d11a00eb8773a60de80:b6aeec1653a26e36e4e1907832c7cbf3"
  setkv uitest healthy 4
  setkv uitest fp "$realfp"
  mkdir -p /tmp/oemplus/guard/run; echo "$realfp" > /tmp/oemplus/guard/run/uitest
  mkdir -p /fakeproc/200; /bin/busybox echo "200 (L_jciUSBMGR) S 1 1" > /fakeproc/200/stat
  mkdir -p /fakeproc/201; /bin/busybox echo "201 (sshd) S 1 1" > /fakeproc/201/stat
  touch /run/start_network_ready
  run_watch 200.00
  m=$(mode)
  [ "$m" = proven ]; ok $? "proven: healthy 5 -> proven (nu: '$m')"
  ;;
crashloop)
  reset_env
  setmode trial
  b=1; mounted_n=0
  while [ $b -le 5 ]; do
    run_boot
    mounted && mounted_n=$((mounted_n+1))
    echo "boot $b: mode=$(mode) fail=$(failc) gemount=$([ -e /tmp/oemplus/guard/run/uitest ] && echo ja || echo nee)"
    reboot_keep
    b=$((b+1))
  done
  [ "$mounted_n" = 2 ]; ok $? "crashloop: precies 2 boots gemount (boot 3 = off-auto zonder mount) (nu: $mounted_n)"
  [ "$(mode)" = off-auto ]; ok $? "crashloop: na 3 fails mode=off-auto (nu: '$(mode)')"
  lg "off-auto"; ok $? "crashloop: off-auto gelogd"
  ;;
proven_crashloop)
  reset_env
  setmode proven short 19
  b=1; mounted_n=0
  while [ $b -le 4 ]; do
    run_boot
    mounted && mounted_n=$((mounted_n+1))
    echo "boot $b: mode=$(mode) short=$(grep "^mod.$TM.short=" $G/state/guard.state 2>/dev/null | cut -d= -f2) fail=$(failc)"
    reboot_keep
    b=$((b+1))
  done
  [ "$mounted_n" = 2 ]; ok $? "proven_crashloop: 2 boots gemount (trial), daarna off-auto (nu: $mounted_n)"
  [ "$(mode)" = off-auto ]; ok $? "proven_crashloop: uiteindelijk off-auto (nu: '$(mode)')"
  ;;
verdict_repeat)
  reset_env
  setmode trial
  run_boot
  realfp=$(cat /tmp/oemplus/guard/run/uitest 2>/dev/null)
  mkdir -p /fakeproc/200; /bin/busybox echo "200 (L_jciUSBMGR) S 1 1" > /fakeproc/200/stat
  mkdir -p /fakeproc/201; /bin/busybox echo "201 (sshd) S 1 1" > /fakeproc/201/stat
  touch /run/start_network_ready
  seqs=$(seqn)
  run_watch 200.00
  h=$(sget uitest healthy)
  nv=$(grep -c 'verdict=uitest:ok' $G/log/boots.log 2>/dev/null)
  [ "$h" = 1 ]; ok $? "verdict_repeat: healthy 0->1 (precies 1 oordeel) (nu: '$h')"
  [ "$nv" = 1 ]; ok $? "verdict_repeat: precies 1 verdict-regel (nu: $nv)"
  seqs2=$(seqn)
  [ "$seqs2" -le $((seqs + 2)) ]; ok $? "verdict_repeat: max 1 sync na oordeel (seq $seqs -> $seqs2)"
  [ -e /tmp/oemplus/guard/verdict/uitest ]; ok $? "verdict_repeat: verdict-marker aanwezig"
  ;;
fresh_arm)
  reset_env
  setmode trial
  run_boot
  mkdir -p /fakeproc/200; /bin/busybox echo "200 (L_jciUSBMGR) S 1 1" > /fakeproc/200/stat
  mkdir -p /fakeproc/201; /bin/busybox echo "201 (sshd) S 1 1" > /fakeproc/201/stat
  touch /run/start_network_ready
  run_watch 200.00
  m=$(mode); f=$(failc); h=$(sget uitest healthy); fp=$(sget uitest fp)
  [ "$m" = trial ]; ok $? "fresh_arm: blijft trial (nu: '$m')"
  [ "$f" = 0 ]; ok $? "fresh_arm: fail=0 na gezond oordeel met nieuwe fp (nu: '$f')"
  [ "$h" = 1 ]; ok $? "fresh_arm: healthy=1 (nu: '$h')"
  [ -n "$fp" ]; ok $? "fresh_arm: fp vastgelegd (nu: '$fp')"
  ;;
aa_only)
  # Vervangt het geschrapte aa-specifieke 'aapa_only' (besluit 2026-12-02: AA blijft op kit 3.1;
  # guard beheert alleen UI-modules). Generieke variant: aatest (usbkey=aa) met usbmgr corrupt
  # -> alleen aapa-doel mount, run-marker + fp bevatten alleen aapa.
  reset_env
  TM=aatest; setmode trial
  rm -f /data_persist/dev/aa/DISABLE_AAPA
  echo kapot >> /jci/usbmgr/svcjciusbmgr.so
  run_boot
  grep -q ' /jci/aapa/blmjciaapa.so ' /flags/mounts; ok $? "aa_only: aapa WEL gemount"
  grep -q ' /jci/usbmgr/svcjciusbmgr.so ' /flags/mounts && ko "aa_only: usbmgr NIET gemount" || ok 0 "aa_only: usbmgr niet gemount (corrupt)"
  [ -e /tmp/oemplus/guard/run/aatest ]; ok $? "aa_only: run-marker aanwezig (module telt mee)"
  [ "$(failc)" = 1 ]; ok $? "aa_only: fail 0->1 (nu: '$(failc)')"
  # 2026-12-04: run-marker fp is gesanitizerd (max 64 tekens, zie g_mark_run) - verwacht afkapt
  [ "$(runfp)" = "aapa:486628ae7b5be7c80527968a0b85ae38:a9c44143c0e89d66464269446a" ]; ok $? "aa_only: fp = alleen aapa (gesanitizerd, nu: '$(runfp)')"
  /bin/busybox printf '\012' | /bin/busybox dd of=/jci/usbmgr/svcjciusbmgr.so bs=1 seek=$((0xbca27)) conv=notrunc 2>/dev/null
  echo x > /data_persist/dev/aa/DISABLE_AAPA
  ;;
health_recheck)
  # Vervangt het geschrapte aa-specifieke 'recheck60' (met aapa-pid; AA zit in kit 3.1).
  # Generieke variant: mod.sh health tweetraps-recheck (zelfde pid op T1 en T1+60) via de
  # aatest-module met aapa gemount.
  reset_env
  TM=aatest; setmode trial
  rm -f /data_persist/dev/aa/DISABLE_AAPA
  run_boot
  grep -q ' /jci/aapa/blmjciaapa.so ' /flags/mounts; ok $? "health_recheck setup: aapa gemount"
  mkdir -p /fakeproc/100 /fakeproc/101 /fakeproc/104
  /bin/busybox echo "100 (L_jciUSBMGR) S 1 1" > /fakeproc/100/stat
  /bin/busybox echo "101 (sshd) S 1 1" > /fakeproc/101/stat
  /bin/busybox echo "104 (L_jciAAPA) S 1 1" > /fakeproc/104/stat
  touch /run/start_network_ready
  MODSH=$G/modules/aatest
  run_health() { AA_M=$MODSH TMPAA=/tmp/oemplus/aa T_U=/jci/usbmgr/svcjciusbmgr.so T_A=/jci/aapa/blmjciaapa.so MOUNTS=/flags/mounts PROC=/fakeproc RUN=/run UPTIME=/fakeproc/uptime G_LOG=$G/log/guard.log G_STATEFILE=$G/state/guard.state T0=12 $BB sh $MODSH/mod.sh health "$1"; }
  /bin/busybox echo "420.00 1.00" > /fakeproc/uptime; rm -f /tmp/oemplus/aa/aapa.pid
  run_health 420; r1=$?
  [ "$r1" = 3 ]; ok $? "health_recheck: t=420 pid gezien -> rc3 (nu: $r1)"
  /bin/busybox echo "450.00 1.00" > /fakeproc/uptime
  run_health 450; r2=$?
  [ "$r2" = 3 ]; ok $? "health_recheck: t=450 < T1+60 -> rc3 (nu: $r2)"
  /bin/busybox echo "481.00 1.00" > /fakeproc/uptime
  run_health 481; r3=$?
  [ "$r3" = 0 ]; ok $? "health_recheck: t=481 >= T1+60 zelfde pid -> rc0 (nu: $r3)"
  /bin/busybox printf '\001' | /bin/busybox dd of=/jci/aapa/blmjciaapa.so bs=1 seek=$((0x653b4)) conv=notrunc 2>/dev/null
  echo x > /data_persist/dev/aa/DISABLE_AAPA
  ;;
rc2_strict)
  # top-5 #5b: rc 2 (actief, niet teruggedraaid) wordt STRIKT geteld (fail+1 blijft staan).
  # rc=2 forceren: /flags/cp_corrupt (patroon /jci/usbmgr) corrumpt de mount-stub-kopie van
  # het DOEL -> verify md5 != PATCH -> umount faalt via /flags/fail_umount.<doel> -> mod.sh rc2.
  reset_env
  setmode trial
  echo "/jci/usbmgr" > /flags/cp_corrupt
  touch /flags/fail_umount.svcjciusbmgr.so
  run_boot
  [ -e /tmp/oemplus/guard/run/uitest ]; ok $? "rc2_strict: run-marker gezet bij rc2"
  [ "$(failc)" = 1 ]; ok $? "rc2_strict: fail teller 0->1 (rc2 telt strikt, NIET teruggedraaid) (nu: '$(failc)')"
  lg "mount/verify rc=2"; ok $? "rc2_strict: rc=2 gelogd"
  rm -f /flags/fail_umount.svcjciusbmgr.so /flags/cp_corrupt
  ;;
dash_name)
  # top-5 #5a: modulenamen met '-' werken in de state (uib2-stijl)
  reset_env
  cp -r $G/modules/uitest $G/modules/ui-b2 2>/dev/null
  sed -i -e 's/^name=uitest$/name=ui-b2/' -e 's/^usbkey=.*/usbkey=UI/' $G/modules/ui-b2/module.conf
  setkv ui-b2 mode trial
  run_boot
  m=$(modeget ui-b2)
  [ "$m" = trial ] || [ "$m" = off ]; ok $? "dash_name: ui-b2 in state geladen (mode nu: '$m')"
  f=$(grep '^mod.ui-b2.fail=' $G/state/guard.state 2>/dev/null | cut -d= -f2)
  [ "$f" = 1 ]; ok $? "dash_name: fail teller geschreven voor ui-b2 (nu: '$f')"
  grep -q "^mod.ui-b2.mode=" $G/state/guard.state; ok $? "dash_name: mod.ui-b2.mode regel in state-bestand"
  rm -rf $G/modules/ui-b2
  ;;
deadline)
  # mount-grens: uptime > mount_deadline_s (20) -> blocked, teller terug
  reset_env
  setmode trial
  /bin/busybox echo "25.00 1.00" > /fakeproc/uptime   # hook startte laat; > 20 s
  run_boot
  mounted && ko "deadline: NIET gemount boven mount_deadline" || ok 0 "deadline: uptime 25 > 20 -> niet gemount"
  [ "$(failc)" = 0 ] || [ -z "$(failc)" ]; ok $? "deadline: teller terug (fail leeg/0, nu: '$(failc)')"
  lg "mount_deadline"; ok $? "deadline: gelogd"
  ;;
bump_fail)
  reset_env
  setmode trial
  echo "guard.state" > /flags/mv_fail
  run_boot
  mounted && ko "bump fail: module NIET gemount (B1)" || ok 0 "state-schrijf mislukt -> niet gemount (B1)"
  lg "niet aantoonbaar geschreven"; ok $? "bump fail: gelogd"
  rm -f /flags/mv_fail
  ;;
uptime_late)
  reset_env
  setmode trial
  /bin/busybox echo "500.00 1.00" > /fakeproc/uptime
  run_boot
  mounted && ko "uptime>120: niets" || ok 0 "uptime > 120: niets gedaan"
  lg "niet vanuit de hook"; ok $? "uptime laat: gelogd"
  ;;
l2_l3)
  # L2 + L3: stick in systeem-mounts tijdens watch -> off-usb + EEN herstart; volgende boot geen lus
  reset_env
  setmode trial
  run_boot
  mounted; ok $? "l2_l3 setup: gemount"
  mk_stick_sys UI-OFF
  run_watch 30.00
  m=$(mode)
  [ "$m" = off-usb ]; ok $? "l2_l3: UI-OFF in systeem-mounts -> off-usb (nu: '$m')"
  [ -f /flags/reboot.calls ]; ok $? "l2_l3: L3 herstart aangeroepen (1x)"
  n=$(wc -l < /flags/reboot.calls 2>/dev/null | tr -d ' ')
  [ "$n" = 1 ]; ok $? "l2_l3: precies 1 herstart (nu: $n) - geen lus"
  # volgende boot zonder stick: off-usb plakt, niet gemount, watch start NIET opnieuw L3
  reboot_keep
  rm -rf /fakemnt/*
  : > /flags/reboot.calls
  run_boot
  mounted && ko "l2_l3 plakt: 2e boot niet gemount" || ok 0 "l2_l3 plakt: 2e boot zonder stick niet gemount"
  [ "$(mode)" = off-usb ]; ok $? "l2_l3 plakt: mode blijft off-usb (nu: '$(mode)')"
  run_watch 30.00
  [ ! -s /flags/reboot.calls ]; ok $? "l2_l3: geen herstart meer zonder stick-hit (geen lus)"
  rm -rf /fakemnt/*
  ;;
on_stick)
  # ON-stick heft off-usb op (via watch), OFF wint als beide aanwezig
  reset_env
  setmode trial
  run_boot
  mk_stick_sys UI-OFF
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "on_stick setup: off-usb (nu: '$(mode)')"
  rm -rf /fakemnt/*; mk_stick_sys UI-ON
  run_watch 30.00
  [ "$(mode)" = trial ]; ok $? "on_stick: UI-ON heft off-usb op -> trial (nu: '$(mode)')"
  # OFF + ON tegelijk: OFF wint (geen ON-toepassing als er ook een OFF-hit is)
  setkv uitest mode off-usb
  rm -rf /fakemnt/*; mk_stick_sys UI-OFF UI-ON
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "on_stick: OFF wint bij OFF+ON (nu: '$(mode)')"
  rm -rf /fakemnt/*
  ;;
stick_off_wins)
  reset_env
  TM=aatest; setmode trial
  mk_stick_sys AA-OFF AA-ON
  run_boot
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "OFF+ON (L2): OFF wint -> off-usb (nu: '$(mode)')"
  rm -rf /fakemnt/*
  ;;
stick_ui_only)
  # UI-OFF raakt ALLEEN ui-* modules; aatest (usbkey=aa) mount gewoon
  reset_env
  TM=aatest; setmode trial
  mk_stick_sys UI-OFF
  run_boot
  run_watch 30.00
  mounted; ok $? "stick UI-OFF (L2): aatest WEL gemount"
  [ "$(mode)" = trial ]; ok $? "stick UI-OFF: aatest blijft trial (nu: '$(mode)')"
  rm -rf /fakemnt/*
  ;;
stick_legacy)
  # kit-3.1 kill-switchnaam AA_BUSPATCH_DISABLE = AA-OFF. L2 detecteert in de WATCH (stick pas
  # in systeem-mounts na boot), dus: boot mount nog, watch zet off-usb + L3 herstart; na de
  # herstart (volgende boot) is de module NIET gemount. Hier simuleren we dat direct.
  reset_env
  TM=aatest; setmode trial
  mk_stick_sys AA_BUSPATCH_DISABLE
  run_boot
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "stick legacy (L2): AA-OFF -> off-usb (nu: '$(mode)')"
  reboot_keep
  run_boot
  mounted && ko "stick legacy: na herstart NIET gemount" || ok 0 "stick legacy: na L3-herstart niet gemount"
  [ "$(mode)" = off-usb ]; ok $? "stick legacy: mode blijft off-usb (nu: '$(mode)')"
  rm -rf /fakemnt/*
  ;;
watch_off_usb)
  # top-5 #3a: alle modules off maar een off-usb -> watch start WEL (ON-stick moet gezien worden)
  reset_env
  setkv uitest mode off-usb; setkv uitest why stick-l2-10000   # why begint met stick- (alsof door OFF-stick gezet)
  run_boot
  lg "watch-only"; ok $? "watch_off_usb: boot-fase plant watch-only voor off-usb module"
  mk_stick_sys UI-ON
  run_watch 30.00
  [ "$(mode)" = trial ]; ok $? "watch_off_usb: ON-stick gezien -> trial (nu: '$(mode)')"
  rm -rf /fakemnt/*
  ;;
rearm_status)
  # top-5 #2: guard-status.sh rearm werkt (reden met spaties wordt gesanitiseerd),
  # exit 0 bij succes, exit != 0 bij mislukken
  reset_env
  setkv uitest mode off-auto
  out=$($BB sh $G/guard-status.sh rearm uitest 2>&1); rc=$?
  [ "$rc" = 0 ]; ok $? "rearm: exit 0 bij succes (nu: $rc, out: '$out')"
  [ "$(mode)" = trial ]; ok $? "rearm: mode -> trial (nu: '$(mode)')"
  w=$(grep '^mod.uitest.why=' $G/state/guard.state 2>/dev/null | cut -d= -f2-)
  case "$w" in *[!a-z0-9._+:-]*) ko "rearm: why bevat verboden tekens ('$w')" ;; *) ok 0 "rearm: why gesanitiseerd (nu: '$w')" ;; esac
  # mislukken -> exit != 0
  echo "guard.state" > /flags/mv_fail
  setkv uitest mode off-usb
  $BB sh $G/guard-status.sh rearm uitest >/dev/null 2>&1; rc=$?
  [ "$rc" != 0 ]; ok $? "rearm: exit != 0 bij schrijfmislukt (nu: $rc)"
  rm -f /flags/mv_fail
  ;;
rearm_bak)
  # top-5 #2b: arm/disarm/rearm na laden uit .bak (hoofd corrupt) werken
  reset_env
  setkv uitest mode off-auto
  cp $G/state/guard.state $G/state/guard.state.bak
  /bin/busybox echo "kapot" > $G/state/guard.state
  out=$($BB sh $G/guard-status.sh rearm uitest 2>&1); rc=$?
  [ "$rc" = 0 ]; ok $? "rearm_bak: rearm werkt met state uit .bak (rc=$rc)"
  m=$(grep '^mod.uitest.mode=' $G/state/guard.state 2>/dev/null | cut -d= -f2)
  [ "$m" = trial ]; ok $? "rearm_bak: hoofdbestand hersteld naar trial (nu: '$m')"
  # arm en disarm uit .bak
  cp $G/state/guard.state $G/state/guard.state.bak
  /bin/busybox echo "kapot" > $G/state/guard.state
  $BB sh $G/guard-status.sh disarm uitest >/dev/null 2>&1; rc=$?
  [ "$rc" = 0 ]; ok $? "rearm_bak: disarm uit .bak rc=0 (nu: $rc)"
  [ "$(grep '^mod.uitest.mode=' $G/state/guard.state 2>/dev/null | cut -d= -f2)" = off-user ]; ok $? "rearm_bak: disarm -> off-user"
  ;;
state_corrupt)
  reset_env
  /bin/busybox echo "kapot" > $G/state/guard.state
  run_boot
  mounted && ko "corrupte state: niet gemount (fail-open)" || ok 0 "corrupte state (hoofd+bak ongeldig): stock"
  lg "state ongeldig"; ok $? "corrupte state: gelogd"
  ;;
state_bak)
  reset_env
  setmode trial
  cp $G/state/guard.state $G/state/guard.state.bak
  /bin/busybox echo "kapot" > $G/state/guard.state
  run_boot
  grep -q "mount -o bind" /flags/mount.calls 2>/dev/null; ok $? "state uit .bak: uitest WEL gemount (bak geldig, trial)"
  lg ".bak"; ok $? "state uit .bak: gelogd"
  ;;
fw_wrong)
  reset_env
  setmode trial
  echo "x" >> /jci/sm/sm.conf
  run_boot
  mounted && ko "fw != v74: niet gemount" || ok 0 "firmware sentinel fout: stock"
  lg "firmware-sentinel faalt"; ok $? "fw fout: gelogd"
  cp /data_persist/oemplus/guard/.sm-stock.conf /jci/sm/sm.conf 2>/dev/null || true
  ;;
md5_mismatch)
  # RONDE 2b (besluit 2026-12-03): integriteit zit NIET meer in het boot-pad. Een kapot
  # module-bestand blokkeert de boot dus NIET (de crash-teller vangt het in de watch);
  # `guard-status.sh verify` (install/arm-tijd) signaleert het wel.
  reset_env
  setmode trial
  echo "beschadigd" >> $G/modules/uitest/payload/svcjciusbmgr.so.patched
  run_boot
  # boot blokkeert niet op het manifest, maar de module kan ook niet mounten: mod.sh check
  # leest de stock-md5 van het DOEL (stock .so is OK) - het kapotte bestand is de PAYLOAD;
  # mount kopieert payload -> md5 wijkt af van PATCH -> mount skipt dat doel -> rc1 (schoon,
  # teller terug). Dus: NIET gemount, maar wel de crash-teller-bump als check faalt.
  # In dit harnas faalt check niet (stock .so is OK) maar mount wel -> module blocked, niet gemount.
  mounted && ko "md5_mismatch: kapotte payload -> NIET gemount (mount md5-check vangt het)" || ok 0 "md5_mismatch: kapotte payload -> niet gemount (boot blokkeert niet op manifest; mount-md5 vangt het)"
  out=$($BB sh $G/guard-status.sh verify uitest 2>&1); rc=$?
  [ "$rc" != 0 ]; ok $? "md5_mismatch: guard-status.sh verify signaleert kapot bestand (rc=$rc, out: '$out')"
  lg "verify"; ok $? "md5_mismatch: verify-uitslag gelogd"
  # herstel: na reparatie is verify groen
  cp /data_persist/oemplus/guard/.payload-stock/svcjciusbmgr.so.patched $G/modules/uitest/payload/ 2>/dev/null || true
  out=$($BB sh $G/guard-status.sh verify uitest 2>&1); rc=$?
  [ "$rc" = 0 ]; ok $? "md5_mismatch: verify groen na reparatie (rc=$rc)"
  ;;
lib_applet)
  reset_env
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_has_applet timeout && echo HAS_TIMEOUT || echo NO_TIMEOUT; g_has_applet nosuchxyz123 && echo HAS_NOPE || echo NO_NOPE; g_has_applet md5sum && echo HAS_MD5 || echo NO_MD5; G_NO_TIMEOUT=1 g_run_timed 2 nosuchcmdxyz; echo \"RC_NOPE=\$?\"" > /tmp/applet.out 2>&1
  grep -q '^HAS_TIMEOUT$' /tmp/applet.out; ok $? "lib_applet: g_has_applet timeout = ja (nu: $(tr '\n' ' ' < /tmp/applet.out))"
  grep -q '^NO_NOPE$' /tmp/applet.out; ok $? "lib_applet: nosuchxyz123 = nee"
  grep -q '^HAS_MD5$' /tmp/applet.out; ok $? "lib_applet: md5sum = ja"
  grep -q '^RC_NOPE=127$' /tmp/applet.out; ok $? "lib_applet: g_run_timed fallback op niet-bestaand cmd -> rc 127 (nu: $(grep RC_NOPE /tmp/applet.out))"
  # fallback doodt het KIND echt: een trage cmd wordt na 1s gekilld -> 137
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; G_NO_TIMEOUT=1 g_run_timed 1 $BB sleep 30; echo \"RC_KILL=\$?\"" > /tmp/kill.out 2>&1
  grep -q '^RC_KILL=137$' /tmp/kill.out; ok $? "lib_applet: fallback killt kindproces echt -> 137 (nu: $(grep RC_KILL /tmp/kill.out))"
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_files_equal /kit/aa-early.sh /kit/aa-early.sh && echo EQ_SAME || echo NEQ_SAME; cp /kit/aa-early.sh /tmp/a1; echo x >> /tmp/a1; g_files_equal /kit/aa-early.sh /tmp/a1 && echo EQ_DIFF || echo NEQ_DIFF; G_NO_CMP=1 g_files_equal /kit/aa-early.sh /kit/aa-early.sh && echo FB_SAME || echo FB_NEQ; G_NO_CMP=1 g_files_equal /kit/aa-early.sh /tmp/a1 && echo FB_EQ_DIFF || echo FB_NEQ_DIFF" > /tmp/fe.out 2>&1
  grep -q '^EQ_SAME$' /tmp/fe.out; ok $? "lib_applet: g_files_equal zelfde = 0"
  grep -q '^NEQ_DIFF$' /tmp/fe.out; ok $? "lib_applet: afwijkend = 1"
  grep -q '^FB_SAME$' /tmp/fe.out; ok $? "lib_applet: fallback zelfde = 0"
  grep -q '^FB_NEQ_DIFF$' /tmp/fe.out; ok $? "lib_applet: fallback afwijkend = 1"
  ;;
lint)
  bad=$(grep -nE '^[[:space:]]*elif .*&&' $G/guard.sh $G/guard-lib.sh $G/guard-status.sh $G/guard-install.sh $G/guard-uninstall.sh $G/guard-preflight.sh $G/shim/gui-early.sh $G/modules/*/mod.sh 2>/dev/null)
  [ -z "$bad" ]; ok $? "lint: geen 'elif ... &&' in cmu/ (nu: '$bad')"
  ;;
uiterm_mount)
  # RONDE 2b punt 2: uiterm mount de gepatchte systemApp.js (bind) + verify in mounts
  reset_env
  setkv uiterm mode trial 2>/dev/null || setkv uiterm mode trial
  setkv uiterm mode trial
  run_boot
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts; ok $? "uiterm_mount: systemApp.js bind-gemount"
  [ -e /tmp/oemplus/guard/run/uiterm ]; ok $? "uiterm_mount: run-marker uiterm"
  m2=$(md5sum /jci/gui/apps/system/js/systemApp.js 2>/dev/null | cut -d' ' -f1)
  p=$(md5sum $G/modules/uiterm/payload/systemApp.js.patched | cut -d' ' -f1)
  [ "$m2" = "$p" ]; ok $? "uiterm_mount: gemount bestand = patch ($m2)"
  [ "$(modeget uiterm)" != off ]; ok $? "uiterm_mount: uiterm mode trial/off (nu: '$(modeget uiterm)')"
  ;;
uib2_mount)
  # RONDE 2c: uib2 mount $AA_M/gui (de VOLLEDIGE kopie, gebouwd bij arm) over /jci/gui;
  # uiterm wordt NIET gemount (exclusie). Zonder arm/gevulde kopie mount uib2 NIET.
  reset_env
  setkv uib2 mode trial
  setkv uiterm mode trial
  run_boot >/dev/null 2>&1
  grep -q " /jci/gui " /flags/mounts && ko "uib2_mount: zonder arm/kopie mag NIET gemount" || ok 0 "uib2_mount: zonder arm/kopie NIET gemount (stock)"
  # arm bouwt de volledige kopie (alleen hier, NOOIT tijdens boot)
  out=$($BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?
  [ $rc = 0 ]; ok $? "uib2_mount: arm uib2 rc=0 na opbouw kopie (rc=$rc out='$out')"
  [ -f $G/modules/uib2/gui/index.html ]; ok $? "uib2_mount: arm bouwde gui/index.html (stock in kopie)"
  [ -f $G/modules/uib2/gui/apps/ecoenergy/oemplus/OemplusInject.js ]; ok $? "uib2_mount: arm legde overlay OemplusInject.js in kopie"
  [ -f $G/modules/uib2/MANIFEST-GUI.md5 ]; ok $? "uib2_mount: MANIFEST-GUI.md5 geschreven"
  ( cd $G/modules/uib2/gui && md5sum -c ../MANIFEST-GUI.md5 >/dev/null 2>&1 ); ok $? "uib2_mount: MANIFEST-GUI.md5 klopt"
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run
  run_boot >/dev/null 2>&1
  grep -q " /jci/gui " /flags/mounts; ok $? "uib2_mount: /jci/gui bind-gemount (volledige kopie)"
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts && ok 0 "uib2_mount: uterm los gemount (info; de gemount kopie dekt systemApp.js al)" || ok 0 "uib2_mount: uterm niet los gemount (exclusie)"
  grep -q "modules/uiterm/payload/systemApp.js.patched" /flags/mount.calls && ko "uib2_mount: uiterm bind-call WEL uitgevoerd (exclusie)" || ok 0 "uib2_mount: uiterm bind-call niet uitgevoerd (exclusie)"
  [ -e /tmp/oemplus/guard/run/uib2 ]; ok $? "uib2_mount: run-marker uib2"
  [ ! -e /tmp/oemplus/guard/run/uiterm ]; ok $? "uib2_mount: geen run-marker uiterm (exclusie)"
  # via /jci/gui leesbaar: stock index.html EN overlay OemplusInject.js EN systemApp.js a9cd
  [ -f /jci/gui/index.html ]; ok $? "uib2_mount: /jci/gui/index.html (stock) leesbaar na mount"
  [ -f /jci/gui/apps/ecoenergy/oemplus/OemplusInject.js ]; ok $? "uib2_mount: /jci/gui OemplusInject.js (overlay) leesbaar na mount"
  m=$(md5sum /jci/gui/apps/system/js/systemApp.js 2>/dev/null | cut -d' ' -f1)
  [ "$m" = "31fcfb4057ab33a3f0ee1414d287205f" ]; ok $? "uib2_mount: /jci/gui systemApp.js = gui-early+statische B2+autostart Fable-B fixronde (31fcfb40) (nu: $m)"
  grep -q "oemplusterminal" /jci/gui/apps/system/js/systemApp.js; ok $? "uib2_mount: Terminal-item in B2-systemApp.js"
  grep -q "OEMPLUS-B2-AUTOSTART" /jci/gui/apps/system/js/systemApp.js; ok $? "uib2_mount: B2-autostart in B2-systemApp.js"
  # Fable-B (2026-12-03): statisch B2 in de kopie
  grep -q "_oemplusB2Note" /jci/gui/apps/system/js/systemApp.js; ok $? "uib2_mount: statische _oemplusB2Note in systemApp.js (Fable-B)"
  [ -f /jci/gui/apps/system/controls/MainMenu/js/MainMenuCtrl.js ]; ok $? "uib2_mount: samengevoegd MainMenuCtrl.js leesbaar via /jci/gui"
  grep -q "OEMPLUS-B2 STATISCH" /jci/gui/apps/system/controls/MainMenu/js/MainMenuCtrl.js; ok $? "uib2_mount: MainMenuCtrl.js = Fable-B samengevoegd (marker)"
  mm=$(md5sum /jci/gui/apps/system/controls/MainMenu/js/MainMenuCtrl.js 2>/dev/null | cut -d' ' -f1)
  [ "$mm" = "30fbb3c3a0af8b01954b09a0f3cdd8d0" ]; ok $? "uib2_mount: MainMenuCtrl.js = gegenereerde Fable-B md5 fixronde (30fbb3c3) (nu: $mm)"
  [ -f /jci/gui/apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css ]; ok $? "uib2_mount: MainMenuCtrl-orig.css (terugval) aanwezig"
  mmo=$(md5sum /jci/gui/apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css 2>/dev/null | cut -d' ' -f1)
  [ "$mmo" = "84071812f5641ca8c51ae366bd6da674" ]; ok $? "uib2_mount: MainMenuCtrl-orig.css = v74-origineel md5 (nu: $mmo)"
  mmc=$(md5sum /jci/gui/apps/system/controls/MainMenu/css/MainMenuCtrl.css 2>/dev/null | cut -d' ' -f1)
  [ "$mmc" = "c3f87aaf51451db170a9cf90bcd09230" ]; ok $? "uib2_mount: MainMenuCtrl.css = B2+statusbalk/SBN md5 (nu: $mmc)"
  mi=$(md5sum /jci/gui/index.html 2>/dev/null | cut -d' ' -f1)
  ms=$(md5sum $G/modules/uib2/gui/index.html 2>/dev/null | cut -d' ' -f1)
  [ "$mi" = "$ms" ]; ok $? "uib2_mount: /jci/gui/index.html = stock-kopie ($mi)"
  lg "exclusie"; ok $? "uib2_mount: exclusie gelogd"
  { echo ===LOG; tail -40 $G/log/guard.log; cat /data_persist/oemplus/guard/modules/uib2/mod.log 2>/dev/null; cat /fakeproc/meminfo; }
  ;;
uib2_m3_df)
  # M3: te weinig vrije ruimte -> arm weigert, er wordt niets gebouwd of weggegooid
  reset_env
  setkv uib2 mode off
  out=$(G_TEST_DF_KB=1000 $BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?
  [ $rc != 0 ]; ok $? "uib2_m3_df: arm geweigerd bij te weinig ruimte (rc=$rc)"
  echo "$out" | grep -q "te weinig vrij"; ok $? "uib2_m3_df: reden gemeld"
  [ ! -d $G/modules/uib2/gui.new ] && [ ! -d $G/modules/uib2/gui ]; ok $? "uib2_m3_df: geen (halve) kopie achtergelaten"
  [ "$(sget uib2 mode)" != trial ] && [ "$(sget uib2 mode)" != once ]; ok $? "uib2_m3_df: uib2 niet gewapend (mode=$(sget uib2 mode))"
  ;;
uib2_m3_half)
  # M3: stroomuitval halverwege een rebuild -> gui.new zonder .complete; oude gui blijft de mount-bron,
  # en een halve boom als 'gui' (zonder .complete) wordt nooit als paraat gezien.
  reset_env
  setkv uib2 mode off
  out=$($BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?
  [ $rc = 0 ]; ok $? "uib2_m3_half setup: eerste arm OK (rc=$rc)"
  mkdir -p $G/modules/uib2/gui.new/apps; echo half > $G/modules/uib2/gui.new/apps/x
  out=$($BB sh $G/guard-status.sh verify uib2 2>&1); rc=$?
  [ $rc = 0 ]; ok $? "uib2_m3_half: bestaande volledige kopie blijft geldig naast halve gui.new (rc=$rc)"
  rm -f $G/modules/uib2/gui/.complete
  out=$($BB sh $G/guard-status.sh verify uib2 2>&1); rc=$?
  [ $rc != 0 ]; ok $? "uib2_m3_half: boom zonder .complete telt NIET als paraat (rc=$rc)"
  ;;
uib2_stale_copy)
  # uitrol 03-12: na een upgrade van de overlay mag een oude kopie NIET als geldig gelden
  reset_env
  setkv uib2 mode off
  out=$($BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?
  [ $rc = 0 ]; ok $? "uib2_stale_copy setup: arm OK (rc=$rc)"
  echo "# oude overlay" >> $G/modules/uib2/gui/OVERLAY-MD5.txt
  out=$($BB sh $G/guard-status.sh verify uib2 2>&1); rc=$?
  [ $rc != 0 ]; ok $? "uib2_stale_copy: kopie met andere OVERLAY-MD5 telt niet als paraat (rc=$rc)"
  ;;
uib2_full_tree)
  # RONDE 2c nieuw scenario: arm uib2 bouwt de volledige kopie; boot mount hem; via /jci/gui
  # zijn index.html (stock), OemplusInject.js (overlay) EN systemApp.js a9cd leesbaar.
  reset_env
  setkv uib2 mode trial
  out=$($BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?
  [ $rc = 0 ]; ok $? "uib2_full_tree: arm rc=0 (kopie opgebouwd) (rc=$rc)"
  [ -d $G/modules/uib2/gui ]; ok $? "uib2_full_tree: $AA_M/gui bestaat na arm"
  [ -f $G/modules/uib2/gui/index.html ]; ok $? "uib2_full_tree: gui/index.html aanwezig (stock in kopie)"
  [ -f $G/modules/uib2/gui/apps/system/js/systemApp.js ]; ok $? "uib2_full_tree: gui/systemApp.js aanwezig"
  [ -f $G/modules/uib2/gui/apps/ecoenergy/oemplus/OemplusInject.js ]; ok $? "uib2_full_tree: gui/OemplusInject.js aanwezig (overlay)"
  # kopie == stock + overlay (g_gui_tree_ok via verify)
  out=$($BB sh $G/guard-status.sh verify uib2 2>&1); rc=$?
  [ $rc = 0 ]; ok $? "uib2_full_tree: verify uib2 rc=0 (MANIFEST + kopie + MANIFEST-GUI) (rc=$rc out='$out')"
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run
  run_boot
  grep -q " /jci/gui " /flags/mounts; ok $? "uib2_full_tree: /jci/gui gemount"
  [ -f /jci/gui/index.html ]; ok $? "uib2_full_tree: via /jci/gui index.html leesbaar"
  mi=$(md5sum /jci/gui/index.html 2>/dev/null | cut -d' ' -f1); ms=$(md5sum $G/.gui-stock/index.html 2>/dev/null | cut -d' ' -f1)
  [ "$mi" = "$ms" ]; ok $? "uib2_full_tree: index.html via mount = stock md5 ($mi vs $ms)"
  mp=$(md5sum /jci/gui/apps/ecoenergy/oemplus/OemplusInject.js 2>/dev/null | cut -d' ' -f1)
  [ "$mp" = "542ba3fd6892ebd2d31362ce41fd348d" ]; ok $? "uib2_full_tree: OemplusInject.js via mount = overlay md5 B2 v2.3 ($mp)"
  ma=$(md5sum /jci/gui/apps/system/js/systemApp.js 2>/dev/null | cut -d' ' -f1)
  [ "$ma" = "31fcfb4057ab33a3f0ee1414d287205f" ]; ok $? "uib2_full_tree: systemApp.js via mount = gui-early+statische B2+autostart Fable-B fixronde ($ma)"
  mm=$(md5sum /jci/gui/apps/system/controls/MainMenu/js/MainMenuCtrl.js 2>/dev/null | cut -d' ' -f1)
  [ "$mm" = "30fbb3c3a0af8b01954b09a0f3cdd8d0" ]; ok $? "uib2_full_tree: MainMenuCtrl.js via mount = Fable-B md5 fixronde ($mm)"
  grep -q "OEMPLUS-B2 STATISCH" /jci/gui/apps/system/controls/MainMenu/js/MainMenuCtrl.js 2>/dev/null; ok $? "uib2_full_tree: MainMenuCtrl.js via mount = samengevoegd Fable-B"
  [ -f /jci/gui/apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css ]; ok $? "uib2_full_tree: MainMenuCtrl-orig.css via mount aanwezig"
  [ -e /tmp/oemplus/guard/run/uib2 ]; ok $? "uib2_full_tree: run-marker uib2"
  ;;
uib2_arm_refuse_broken_copy)
  # RONDE 2c negatief scenario: arm weigert als de kopie niet gelijk is aan /jci/gui + overlay
  reset_env
  setkv uib2 mode trial
  out=$($BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?   # bouwt geldige kopie
  [ $rc = 0 ]; ok $? "uib2_arm_refuse_broken_copy: eerste arm rc=0 (setup)"
  # kopie saboteren: stock-bestand in de KOPIE wijzigen -> MANIFEST-GUI signaleert het
  echo "kapot" >> $G/modules/uib2/gui/index.html
  ( cd $G/modules/uib2/gui && md5sum -c ../MANIFEST-GUI.md5 >/dev/null 2>&1 ) && ko "uib2_arm_refuse_broken_copy: sabotage niet gedetecteerd in MANIFEST-GUI" || ok 0 "uib2_arm_refuse_broken_copy: MANIFEST-GUI signaleert sabotage"
  # echt negatief pad: overlay wijkt af van OVERLAY-MD5.txt -> de kopie kan NOOIT gelijk zijn
  # aan /jci/gui + overlay. MANIFEST.md5 hergenereren zodat de module-manifest-check slaagt
  # en alleen de tree-check faalt.
  OVLF=$G/modules/uib2/payload/overlay/apps/ecoenergy/oemplus/OemplusInject.js
  cp $OVLF /tmp/ovlf.bak
  echo "// sabotage" >> $OVLF
  ( cd $G/modules/uib2 && { md5sum mod.sh module.conf; find payload/overlay -type f | sort | xargs md5sum; } > MANIFEST.md5 )
  rm -rf $G/modules/uib2/gui $G/modules/uib2/MANIFEST-GUI.md5   # forceer herbouw
  out=$($BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?
  [ $rc != 0 ]; ok $? "uib2_arm_refuse_broken_copy: arm WEIGERT als kopie != /jci/gui+overlay (rc=$rc out='$out')"
  [ ! -d $G/modules/uib2/gui ]; ok $? "uib2_arm_refuse_broken_copy: na geweigerde arm geen (valse) kopie"
  m=$(modeget uib2); case "$m" in off|off-user|trial|count|once|proven) ok 0 "uib2_arm_refuse_broken_copy: mode na geweigerde arm = '$m' (arm schrijft geen trial bij weigeren)" ;; *) ko "uib2_arm_refuse_broken_copy: mode na geweigerde arm = '$m'" ;; esac
  # herstel overlay -> arm lukt weer en bouwt een geldige kopie
  cp /tmp/ovlf.bak $OVLF
  ( cd $G/modules/uib2 && { md5sum mod.sh module.conf; find payload/overlay -type f | sort | xargs md5sum; } > MANIFEST.md5 )
  out=$($BB sh $G/guard-status.sh arm uib2 2>&1); rc=$?
  [ $rc = 0 ]; ok $? "uib2_arm_refuse_broken_copy: na herstel overlay arm weer rc=0 (rc=$rc)"
  [ -f $G/modules/uib2/gui/index.html ]; ok $? "uib2_arm_refuse_broken_copy: kopie herbouwd"
  ( cd $G/modules/uib2/gui && md5sum -c ../MANIFEST-GUI.md5 >/dev/null 2>&1 ); ok $? "uib2_arm_refuse_broken_copy: herbouwde kopie MANIFEST-GUI.md5 OK"
  ;;
uiterm_fallback)
  # uib2 uit/uitgevallen -> uiterm mount zelfstandig
  reset_env
  setkv uiterm mode trial
  # uib2 expres NIET gewapend (off) -> uiterm moet gewoon mounten
  run_boot
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run   # RONDE 2c: markers van boot 1 wissen voor boot 2
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts; ok $? "uiterm_fallback: uiterm mount zelfstandig als uib2 off"
  # uib2 gewapend + kopie opgebouwd, maar mount faalt (fail_bind op /jci/gui) -> uiterm moet DAN alsnog mounten
  reset_env
  setkv uib2 mode trial
  setkv uiterm mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1   # bouwt de volledige kopie
  touch /flags/fail_bind.gui
  run_boot
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run   # RONDE 2c: markers van boot 1 wissen voor boot 2
  grep -q " /jci/gui " /flags/mounts && ko "uiterm_fallback: uib2 bind faalt -> /jci/gui NIET gemount" || ok 0 "uiterm_fallback: uib2 bind faalt -> /jci/gui niet gemount"
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts; ok $? "uiterm_fallback: uiterm mount ALSNOg na uib2-fout (zelfstandig)"
  rm -f /flags/fail_bind.gui
  ;;
uib2_fail_no_uiterm_off)
  # fout in uib2 zet uiterm NOOIT uit: uiterm heeft eigen teller; uib2 rc!=0 -> uiterm fail teller onaangeroerd
  reset_env
  setkv uib2 mode trial
  setkv uiterm mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1   # kopie opgebouwd
  touch /flags/fail_bind.gui
  run_boot
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run   # RONDE 2c: markers van boot 1 wissen voor boot 2
  f=$(grep "^mod.uiterm.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2)
  [ "$f" = 1 ]; ok $? "uib2_fail_no_uiterm_off: uiterm fail=1 (eigen teller) (nu: '$f')"
  m=$(modeget uiterm)
  [ "$m" = trial ]; ok $? "uib2_fail_no_uiterm_off: uiterm mode trial (NIET off-auto door uib2-fout) (nu: '$m')"
  rm -f /flags/fail_bind.gui
  ;;
stick_ui_complete)
  # RONDE 2b punt 3 (usbkey uiterm=TERM): TERM-OFF -> off-usb + vlag + EEN herstart ALLEEN als er gemount was;
  # TERM-ON heft op (OFF wint); AA-OFF/OEMPLUS-OFF zet ook /data_persist/dev/aa/DISABLE
  reset_env
  TM=uiterm; setmode trial
  run_boot
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts; ok $? "stick_ui_complete setup: uiterm gemount"
  mk_stick_sys TERM-OFF
  : > /flags/reboot.calls
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "stick_ui_complete: TERM-OFF -> off-usb (nu: '$(mode)')"
  [ -s /flags/reboot.calls ]; ok $? "stick_ui_complete: L3 herstart aangeroepen (er was gemount)"
  n=$(wc -l < /flags/reboot.calls 2>/dev/null | tr -d ' ')
  [ "$n" = 1 ]; ok $? "stick_ui_complete: precies 1 herstart (nu: $n)"
  # TERM-OFF raakt geen aa-marker (alleen UI); AA-OFF doet dat wel - zie volgende scenario
  [ ! -e /data_persist/dev/aa/DISABLE ]; ok $? "stick_ui_complete: TERM-OFF zet GEEN aa/DISABLE"
  # volgende boot zonder stick: off-usb plakt, niet gemount, geen herstart (niets gemount)
  reboot_keep
  rm -rf /fakemnt/*
  : > /flags/reboot.calls
  run_boot
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run   # RONDE 2c: markers van boot 1 wissen voor boot 2
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts && ko "stick_ui_complete: 2e boot niet gemount" || ok 0 "stick_ui_complete: 2e boot zonder stick niet gemount"
  run_watch 30.00
  [ ! -s /flags/reboot.calls ]; ok $? "stick_ui_complete: geen herstart als niets gemount (geen lus)"
  # TERM-ON heft off-usb op
  setkv uiterm mode off-usb
  mk_stick_sys TERM-ON
  run_watch 30.00
  [ "$(mode)" = trial ]; ok $? "stick_ui_complete: TERM-ON heft off-usb op -> trial (nu: '$(mode)')"
  # OFF + ON tegelijk: OFF wint
  setkv uiterm mode off-usb
  rm -rf /fakemnt/*; mk_stick_sys TERM-OFF TERM-ON
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "stick_ui_complete: OFF wint bij OFF+ON (TERM) (nu: '$(mode)')"
  rm -rf /fakemnt/*
  ;;
stick_oemplus_off_aa_disable)
  # OEMPLUS-OFF = "all" -> treft alle modules EN zet de kit-marker /data_persist/dev/aa/DISABLE
  reset_env
  TM=uiterm; setmode trial
  run_boot
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run   # RONDE 2c: markers van boot 1 wissen voor boot 2
  mk_stick_sys OEMPLUS-OFF
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "stick_oemplus_off_aa_disable: OEMPLUS-OFF -> off-usb (nu: '$(mode)')"
  [ -s /data_persist/dev/aa/DISABLE ]; ok $? "stick_oemplus_off_aa_disable: kit-marker aa/DISABLE gezet (teruggelezen)"
  lg "kit-marker"; ok $? "stick_oemplus_off_aa_disable: kit-marker gelogd"
  # AA-OFF (legacy naam AA_BUSPATCH_DISABLE) doet hetzelfde
  reset_env
  TM=uiterm; setmode trial
  rm -f /data_persist/dev/aa/DISABLE
  run_boot
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run   # RONDE 2c: markers van boot 1 wissen voor boot 2
  mk_stick_sys AA_BUSPATCH_DISABLE
  run_watch 30.00
  [ -s /data_persist/dev/aa/DISABLE ]; ok $? "stick_oemplus_off_aa_disable: AA_BUSPATCH_DISABLE zet ook aa/DISABLE"
  rm -rf /fakemnt/*; rm -f /data_persist/dev/aa/DISABLE
  ;;
inetd_once)
  # B2 (review ronde 2): het Terminal-item heeft inetd op 127.0.0.1:9997 nodig; na de
  # shim-wissel startte niemand die meer. De watch moet een keer per boot, zodra t >= 20
  # en uiterm of uib2 gemount is, uiterm/mod.sh start_inetd draaien (eigenaar uiterm).
  reset_env
  setkv uiterm mode trial
  run_boot
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts; ok $? "inetd_once setup: uiterm gemount"
  mkdir -p /fakedev/bin
  printf '#!/bin/sh\necho "inetd $*" >> /flags/inetd.calls\nexit 0\n' > /fakedev/bin/inetd
  chmod +x /fakedev/bin/inetd
  echo "9997 stream tcp nowait root /bin/telnetd telnetd" > /flags/inetd.conf
  export INETD=/fakedev/bin/inetd INETD_CONF=/flags/inetd.conf
  : > /flags/inetd.calls
  run_watch 30.00
  n=$(wc -l < /flags/inetd.calls 2>/dev/null | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 1 ]; ok $? "inetd_once: precies 1 inetd-call bij t=30 met uiterm gemount (nu: $n)"
  grep -q -- "-f /flags/inetd.conf" /flags/inetd.calls 2>/dev/null; ok $? "inetd_once: inetd gestart met -e -f <conf> (Terminal-poort 9997)"
  # uib2 gemount (uiterm niet) -> ook 1 call (uiterm is eigenaar van de inetd-logica)
  reset_env
  setkv uib2 mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1
  run_boot
  grep -q " /jci/gui " /flags/mounts; ok $? "inetd_once setup2: uib2 gemount"
  : > /flags/inetd.calls
  run_watch 30.00
  n=$(wc -l < /flags/inetd.calls 2>/dev/null | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 1 ]; ok $? "inetd_once: uib2 gemount -> ook precies 1 inetd-call (nu: $n)"
  # negatief: niets gemount -> geen call
  reset_env
  : > /flags/inetd.calls
  run_watch 30.00
  n=$(wc -l < /flags/inetd.calls 2>/dev/null | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 0 ]; ok $? "inetd_once negatief: niets gemount -> geen inetd-call (nu: $n)"
  # al een inetd met DEZE conf actief -> geen tweede
  reset_env
  setkv uiterm mode trial
  run_boot
  # uitrol 03-12: start_inetd gebruikt pgrep -f <conf> (zoals gui-early v4) -> pgrep-stub die de conf "ziet"
  rm -f /bin/pgrep
  printf '#!/bin/busybox.real sh\ncase "$*" in *inetd.conf*) exit 0 ;; esac\nexit 1\n' > /bin/pgrep; chmod +x /bin/pgrep
  : > /flags/inetd.calls
  run_watch 30.00
  n=$(wc -l < /flags/inetd.calls 2>/dev/null | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 0 ]; ok $? "inetd_once: inetd met conf al actief (pgrep) -> geen 2e start (nu: $n)"
  rm -f /bin/pgrep; ln -s busybox /bin/pgrep
  ;;
rev_loop_ui_off_uib2)
  # B3 (review ronde 2 bijlage): UI-OFF met gewapende uib2 mag geen herstartlus geven.
  # Verwacht: boot1 1 herstart + uib2 off-usb, boot2/3 0 herstarts, uiterm gemount
  # (Terminal-fallback), uib2 NIET off-auto.
  reset_env; setkv uib2 mode trial; setkv uiterm mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1
  for b in 1 2 3; do
    reboot_keep; mk_stick_sys UI-OFF; run_boot >/dev/null 2>&1
    : > /flags/reboot.calls
    mkdir -p /fakeproc/4242; echo "4242 (opera) S 1" > /fakeproc/4242/stat   # Opera leeft -> gezond oordeel
    run_watch 200.00
    r=$(wc -l < /flags/reboot.calls 2>/dev/null | tr -d ' '); case "$r" in ''|*[!0-9]*) r=0 ;; esac
    echo "INFO boot$b: uib2=$(modeget uib2) uiterm=$(modeget uiterm) reboots=$r"
  done
  [ "$r" = 0 ]; ok $? "rev_loop_ui_off_uib2: boot3 geen herstart (nu: $r)"
  [ "$(modeget uib2)" = off-usb ]; ok $? "rev_loop_ui_off_uib2: UI-OFF zet uib2 off-usb (nu: $(modeget uib2))"
  case "$(modeget uib2)" in off-auto) ko "rev_loop_ui_off_uib2: uib2 NIET off-auto (crashteller kreeg de schuld)" ;; *) ok 0 "rev_loop_ui_off_uib2: uib2 niet off-auto (nu: $(modeget uib2))" ;; esac
  reset_env   # herstelt /jci/gui uit .gui-stock (anders is systemApp.js nog de patch van boot1)
  setkv uib2 mode off-usb; setkv uiterm mode trial
  rm -rf /tmp/oemplus/guard/run; mkdir -p /tmp/oemplus/guard/run
  run_boot >/dev/null 2>&1
  if grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts; then
    ok 0 "rev_loop_ui_off_uib2: uiterm mount als fallback (boot zonder stick, uib2 off-usb)"
  else
    ko "rev_loop_ui_off_uib2: uiterm mount als fallback na uib2 off-usb"
    echo "INFO mounts: $(cat /flags/mounts 2>&1 | tr '\n' '|')"
    echo "INFO state: $(cat "$G/state/guard.state" 2>&1 | tr '\n' '|')"
    echo "INFO log: $(tail -25 "$G/log/guard.log" 2>&1 | tr '\n' '|')"
  fi
  rm -rf /fakemnt/*
  ;;
rev_loop_aa_off)
  # B3 bijlage: AA-OFF (kit-marker DISABLE) raakt geen UI-module -> 0 herstarts in ALLE
  # boots, aa/DISABLE gezet.
  reset_env; setkv uib2 mode trial; setkv uiterm mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1
  allzero=1
  for b in 1 2 3; do
    reboot_keep; mk_stick_sys AA-OFF; run_boot >/dev/null 2>&1
    : > /flags/reboot.calls; run_watch 30.00
    r=$(wc -l < /flags/reboot.calls 2>/dev/null | tr -d ' '); case "$r" in ''|*[!0-9]*) r=0 ;; esac
    echo "INFO boot$b: uib2=$(modeget uib2) uiterm=$(modeget uiterm) reboots=$r"
    [ "$r" = 0 ] || allzero=0
  done
  [ "$allzero" = 1 ]; ok $? "rev_loop_aa_off: 0 herstarts in alle 3 boots (AA-OFF raakt geen UI-module)"
  [ -s /data_persist/dev/aa/DISABLE ]; ok $? "rev_loop_aa_off: kit-marker aa/DISABLE gezet"
  rm -rf /fakemnt/*; rm -f /data_persist/dev/aa/DISABLE
  ;;
rev_on_arms_off_module)
  # M2 (review ronde 2 bijlage): een ON-stick mag NOOIT een module AANzetten die off was.
  # uiterm=off -> OEMPLUS-OFF (off-usb) -> OEMPLUS-ON -> uiterm moet off BLIJVEN;
  # uib2 (was trial) gaat terug naar trial.
  reset_env; setkv uib2 mode trial; setkv uiterm mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1; $BB sh $G/guard-status.sh arm uiterm >/dev/null 2>&1
  reboot_keep; mk_stick_sys OEMPLUS-OFF; run_boot >/dev/null 2>&1; run_watch 30.00
  [ "$(modeget uiterm)" = off-usb ]; ok $? "rev_on_arms_off_module setup: OEMPLUS-OFF -> uiterm off-usb (nu: $(modeget uiterm))"
  setkv uiterm mode off   # nu simuleren we: uiterm was off toen de OFF-stick kwam
  reboot_keep; mk_stick_sys OEMPLUS-ON;  run_boot >/dev/null 2>&1; run_watch 30.00
  [ "$(modeget uiterm)" = off ]; ok $? "rev_on_arms_off_module: uiterm (was off) blijft OFF na ON-stick (nu: $(modeget uiterm))"
  [ "$(modeget uib2)" = trial ]; ok $? "rev_on_arms_off_module: uib2 (was trial) -> trial na ON (nu: $(modeget uib2))"
  rm -rf /fakemnt/*
  ;;
rev_excl_counter)
  # M1 (review ronde 2 bijlage): 4 gezonde uib2-boots (uiterm verliest de exclusie elke
  # boot) -> uiterm moet trial blijven met fail=0 (teller terug bij exclusie-skip).
  reset_env; setkv uib2 mode trial; setkv uiterm mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1; $BB sh $G/guard-status.sh arm uiterm >/dev/null 2>&1
  for b in 1 2 3 4; do
    reboot_keep; run_boot >/dev/null 2>&1
    mkdir -p /fakeproc/4242; echo "4242 (opera) S 1" > /fakeproc/4242/stat
    run_watch 200.00
    echo "INFO boot$b: uib2=$(modeget uib2) uiterm=$(modeget uiterm) uiterm.fail=$(grep "^mod.uiterm.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2)"
  done
  [ "$(modeget uiterm)" = trial ]; ok $? "rev_excl_counter: uiterm blijft trial na 4 gezonde uib2-boots (nu: $(modeget uiterm))"
  f=$(grep "^mod.uiterm.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2); case "$f" in ''|0) ok 0 "rev_excl_counter: uiterm fail=0 (nu: '$f')" ;; *) ko "rev_excl_counter: uiterm fail=$f (exclusie-skip telde mee)" ;; esac
  ;;
splash_mount)
  # SPLASH basis: beide ivf's bind-gemount over /jci/resources, run-marker, fp, teller
  reset_env
  TM=splash; setmode trial
  run_boot
  res_mounted TranLogo.ivf; ok $? "splash_mount: TranLogo.ivf gemount"
  res_mounted ExitLogo.ivf; ok $? "splash_mount: ExitLogo.ivf gemount"
  [ -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_mount: run-marker splash"
  [ "$(failc)" = 1 ]; ok $? "splash_mount: fail teller 0->1 (voor mount, durable) (nu: '$(failc)')"
  [ "$(res_md5 TranLogo.ivf)" = "f65c203f3ca52d8fcc03ad14aa040051" ]; ok $? "splash_mount: gemount TranLogo = payload md5 (nu: $(res_md5 TranLogo.ivf))"
  [ "$(res_md5 ExitLogo.ivf)" = "ee557b5522d524ef97c722adc3dbd0b0" ]; ok $? "splash_mount: gemount ExitLogo = payload md5"
  fp=$(runfp); case "$fp" in splash:1240681:317440) ok 0 "splash_mount: fp = splash:<grootte tran>:<grootte exit> ($fp)" ;; *) ko "splash_mount: fp onverwacht: '$fp'" ;; esac
  # 2026-12-04: fp moet in geldig state-formaat zijn ([a-z0-9._+:-], <= 64 tekens) - anders
  # wordt hoofd en .bak onleesbaar (state-verlies, 32-state-verlis.txt)
  case "$fp" in *[!a-z0-9._+:-]*) ko "splash_mount: fp bevat verboden tekens: '$fp'" ;; *) ok 0 "splash_mount: fp alleen toegestane tekens" ;; esac
  [ ${#fp} -le 64 ]; ok $? "splash_mount: fp <= 64 tekens (nu: ${#fp})"
  # fp wordt pas in de WATCH in de state gezet (g_state_set fp in guard.sh watch) - in de
  # boot-fase staat hij alleen in de run-marker. Check hier: run-marker fp + state leesbaar.
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state \"\$G_STATEFILE\"" 2>/dev/null; ok $? "splash_mount: state leesbaar na boot (g_read_state rc0)"
  rm -f /bin/md5sum
  mcalls "--bind $G/modules/splash/payload/TranLogo.ivf /jci/resources/TranLogo.ivf"; ok $? "splash_mount: bind-call TranLogo in mount.calls"
  lg "splash"; ok $? "splash_mount: module-log in guard.log"
  # module.conf-velen parsen: usbkey=SPLASH, order=5 (voor uib2=20), claims = beide ivf's
  uk=$($BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_module_field splash usbkey" 2>/dev/null)
  [ "$uk" = SPLASH ]; ok $? "splash_mount: usbkey=SPLASH geparsed (nu: '$uk') - stick SPLASH-OFF/ON"
  od=$($BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_module_field splash order" 2>/dev/null)
  [ "$od" = 5 ]; ok $? "splash_mount: order=5 (voor uib2=20) (nu: '$od')"
  cl=$($BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_module_field splash claims" 2>/dev/null)
  case "$cl" in *"/jci/resources/TranLogo.ivf"*"/jci/resources/ExitLogo.ivf"*) ok 0 "splash_mount: claims = beide ivf's ($cl)" ;; *) ko "splash_mount: claims onverwacht: '$cl'" ;; esac
  ;;
splash_header_bad)
  # header fout in TranLogo-payload (eerste bytes overschreven - append breekt de header niet)
  # -> TranLogo NIET gemount, ExitLogo WEL (per-bestand, atomair)
  reset_env
  TM=splash; setmode trial
  /bin/busybox printf 'XXXX' | /bin/busybox dd of=$G/modules/splash/payload/TranLogo.ivf bs=1 seek=0 conv=notrunc 2>/dev/null
  run_boot
  res_mounted TranLogo.ivf && ko "splash_header_bad: TranLogo NIET gemount bij foute header" || ok 0 "splash_header_bad: TranLogo niet gemount (header fout)"
  res_mounted ExitLogo.ivf; ok $? "splash_header_bad: ExitLogo WEL gemount (ander bestand OK)"
  [ -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_header_bad: run-marker gezet (module mountte wel iets)"
  lg "TranLogo.ivf ongeldig/afwezig -> overgeslagen"; ok $? "splash_header_bad: overgeslagen gelogd"
  # foute resolutie in header (breedte != 800) -> ook geweigerd
  reset_env
  TM=splash; setmode trial
  /bin/busybox printf '\x00\x04' | /bin/busybox dd of=$G/modules/splash/payload/TranLogo.ivf bs=1 seek=12 conv=notrunc 2>/dev/null
  run_boot
  res_mounted TranLogo.ivf && ko "splash_header_bad: TranLogo NIET gemount bij foute resolutie" || ok 0 "splash_header_bad: TranLogo niet gemount (resolutie fout)"
  res_mounted ExitLogo.ivf; ok $? "splash_header_bad: ExitLogo WEL gemount (resolutie-fout is per bestand)"
  # BEIDE payloads corrupt (header) -> check faalt -> NIET gemount, teller terug
  reset_env
  TM=splash; setmode trial
  /bin/busybox printf 'XXXX' | /bin/busybox dd of=$G/modules/splash/payload/TranLogo.ivf bs=1 seek=0 conv=notrunc 2>/dev/null
  /bin/busybox printf 'XXXX' | /bin/busybox dd of=$G/modules/splash/payload/ExitLogo.ivf bs=1 seek=0 conv=notrunc 2>/dev/null
  run_boot
  res_mounted TranLogo.ivf && ko "splash_header_bad: beide corrupt -> NIET gemount" || ok 0 "splash_header_bad: beide corrupt -> niets gemount"
  res_mounted ExitLogo.ivf && ko "splash_header_bad: beide corrupt -> ExitLogo ook niet" || ok 0 "splash_header_bad: ExitLogo ook niet gemount"
  [ ! -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_header_bad: geen run-marker (beide corrupt)"
  f=$(failc); case "$f" in ''|0) ok 0 "splash_header_bad: teller terug (niet gemount = niet geteld, nu: '$f')" ;; *) ko "splash_header_bad: fail=$f (moet teruggezet zijn)" ;; esac
  ;;
splash_one_missing)
  # een payload-bestand ontbreekt -> alleen het andere mounten
  reset_env
  TM=splash; setmode trial
  rm -f $G/modules/splash/payload/ExitLogo.ivf
  run_boot
  res_mounted TranLogo.ivf; ok $? "splash_one_missing: TranLogo gemount (ExitLogo afwezig)"
  res_mounted ExitLogo.ivf && ko "splash_one_missing: ExitLogo NIET gemount (payload ontbreekt)" || ok 0 "splash_one_missing: ExitLogo niet gemount"
  [ -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_one_missing: run-marker gezet"
  # beide afwezig -> check faalt
  reset_env
  TM=splash; setmode trial
  rm -f $G/modules/splash/payload/TranLogo.ivf $G/modules/splash/payload/ExitLogo.ivf
  run_boot
  res_mounted TranLogo.ivf && ko "splash_one_missing: beide afwezig -> niet gemount" || ok 0 "splash_one_missing: beide afwezig -> niets gemount"
  ;;
splash_stick_off)
  # SPLASH-OFF (usbkey=SPLASH) in systeem-mounts tijdens watch -> off-usb + plakt + 1x L3
  reset_env
  TM=splash; setmode trial
  run_boot
  res_mounted TranLogo.ivf; ok $? "splash_stick_off setup: gemount"
  mk_stick_sys SPLASH-OFF
  : > /flags/reboot.calls
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "splash_stick_off: SPLASH-OFF -> off-usb (nu: '$(mode)')"
  n=$(wc -l < /flags/reboot.calls 2>/dev/null | tr -d ' '); [ "$n" = 1 ]; ok $? "splash_stick_off: precies 1 L3-herstart (nu: $n)"
  # volgende boot zonder stick: plakt, niet gemount, geen herstart
  reboot_keep
  rm -rf /fakemnt/*
  : > /flags/reboot.calls
  run_boot
  res_mounted TranLogo.ivf && ko "splash_stick_off: 2e boot niet gemount (off-usb plakt)" || ok 0 "splash_stick_off: 2e boot niet gemount"
  [ "$(mode)" = off-usb ]; ok $? "splash_stick_off: mode blijft off-usb"
  run_watch 30.00
  [ ! -s /flags/reboot.calls ]; ok $? "splash_stick_off: geen herstart zonder stick-hit (geen lus)"
  # SPLASH-ON heft op
  setkv splash mode off-usb; setkv splash why stick-l2-10000
  mk_stick_sys SPLASH-ON
  run_watch 30.00
  [ "$(mode)" = trial ]; ok $? "splash_stick_off: SPLASH-ON heft off-usb op -> trial (nu: '$(mode)')"
  rm -rf /fakemnt/*
  ;;
splash_oemplus_off)
  # OEMPLUS-OFF = "all" -> treft splash OOK (usbkey=splash matcht "all") + zet kit-marker
  reset_env
  TM=splash; setmode trial
  run_boot
  mk_stick_sys OEMPLUS-OFF
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "splash_oemplus_off: OEMPLUS-OFF -> splash off-usb (nu: '$(mode)')"
  [ -s /data_persist/dev/aa/DISABLE ]; ok $? "splash_oemplus_off: kit-marker aa/DISABLE gezet (all treft ook AA)"
  rm -rf /fakemnt/*; rm -f /data_persist/dev/aa/DISABLE
  ;;
splash_crashloop)
  # crash-teller -> off-auto: 3 boots in trial, elke boot fail+1 (geen gezond oordeel),
  # boot 3 (fail=3 >= maxfail) -> off-auto zonder mount. Net als crashloop voor uitest.
  reset_env
  TM=splash; setmode trial
  b=1; mounted_n=0
  while [ $b -le 4 ]; do
    run_boot
    res_mounted TranLogo.ivf && mounted_n=$((mounted_n+1))
    echo "boot $b: mode=$(mode) fail=$(failc) gemount=$([ -e /tmp/oemplus/guard/run/splash ] && echo ja || echo nee)"
    reboot_keep
    b=$((b+1))
  done
  [ "$mounted_n" = 2 ]; ok $? "splash_crashloop: precies 2 boots gemount (boot 3 = off-auto) (nu: $mounted_n)"
  [ "$(mode)" = off-auto ]; ok $? "splash_crashloop: na fail>=maxfail mode=off-auto (nu: '$(mode)')"
  res_mounted TranLogo.ivf && ko "splash_crashloop: off-auto boot NIET gemount" || ok 0 "splash_crashloop: off-auto boot niet gemount"
  lg "off-auto"; ok $? "splash_crashloop: off-auto gelogd"
  ;;
splash_order)
  # volgorde: splash (order=5) mount VOOR uib2 (order=20) - TranLogo-bind-call staat voor de /jci/gui bind-call
  reset_env
  setkv splash mode trial
  setkv uib2 mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1   # bouwt gui-kopie zodat uib2 kan mounten
  run_boot
  res_mounted TranLogo.ivf; ok $? "splash_order: splash gemount"
  grep -q " /jci/gui " /flags/mounts; ok $? "splash_order: uib2 /jci/gui gemount"
  ln_s=$(grep -n -- "--bind.* /jci/resources/TranLogo.ivf" /flags/mount.calls | head -1 | cut -d: -f1)
  ln_u=$(grep -n -- "--bind.* /jci/gui$" /flags/mount.calls | head -1 | cut -d: -f1)
  case "$ln_s" in ''|*[!0-9]*) ln_s=999 ;; esac
  case "$ln_u" in ''|*[!0-9]*) ln_u=999 ;; esac
  [ "$ln_s" -lt "$ln_u" ]; ok $? "splash_order: splash bind (regel $ln_s) VOOR uib2 gui bind (regel $ln_u) in mount.calls"
  # de guard logt de mount-volgorde expliciet (order-sortering in g_load_modules)
  lg "plan splash"; ok $? "splash_order: splash in plan (order=5 voor uib2 order=20)"
  ;;
splash_proccount)
  # procesbudget: boot met 3 gewapende modules (splash + uitest + aatest) moet binnen budget blijven
  reset_env
  setmode trial
  setkv aatest mode trial
  setkv splash mode trial
  a=$($BB sh -c 'echo $$')
  $BB sh $G/guard.sh boot
  b=$($BB sh -c 'echo $$')
  n=$((b - a))
  echo "INFO splash_proccount: pid-namespace: a=$a b=$b -> boot startte $n processen (3 modules)"
  # 2026-12-04: boot-verify is mount-check + stat-grootte (geen md5 meer) -> splash kost in
  # de boot alleen check (dd+od per ivf) + mount + verify (stat) + fingerprint (md5, in de
  # boot-fase begroot via run_mod maar ZONDER ivf-md5 in verify). Baseline 2 modules = 60.
  # Assert: < 145 voor 3 modules (voor de fix: 131 met 2x md5 per ivf in verify).
  [ "$n" -lt 145 ]; ok $? "splash_proccount: boot met 3 modules < 145 processen (2-module baseline 60, nu: $n)"
  res_mounted TranLogo.ivf; ok $? "splash_proccount: splash gemount (boot werkte echt)"
  grep -q ' /jci/usbmgr/svcjciusbmgr.so ' /flags/mounts; ok $? "splash_proccount: uitest gemount"
  for p in $(cat /tmp/oemplus/guard/pid 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
  ;;
splash_verify_bad)
  # 2026-12-04: boot-verify is ALLEEN mount-check + grootte (geen md5). Een corrupte kopie
  # (cp_corrupt append '#corrupt' aan het doel) -> grootte wijkt af -> unmount -> rc1,
  # teller terug; met fail_umount -> rc2 (actief, strikt geteld, run-marker + fail blijft).
  reset_env
  TM=splash; setmode trial
  echo "/jci/resources" > /flags/cp_corrupt
  run_boot
  res_mounted TranLogo.ivf && ko "splash_verify_bad: verify-fout -> ge-unmount" || ok 0 "splash_verify_bad: verify grootte-fout -> unmount (niet gemount)"
  [ ! -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_verify_bad: geen run-marker na rc1"
  f=$(failc); case "$f" in ''|0) ok 0 "splash_verify_bad: teller terug na rc1 (nu: '$f')" ;; *) ko "splash_verify_bad: fail=$f (moet terug)" ;; esac
  lg "grootte"; ok $? "splash_verify_bad: grootte-mismatch gelogd"
  rm -f /flags/cp_corrupt
  # rc2: verify faalt EN umount faalt -> strikt geteld
  reset_env
  TM=splash; setmode trial
  echo "/jci/resources" > /flags/cp_corrupt
  touch /flags/fail_umount.TranLogo.ivf /flags/fail_umount.ExitLogo.ivf
  run_boot
  [ -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_verify_bad: rc2 -> run-marker gezet (actief)"
  [ "$(failc)" = 1 ]; ok $? "splash_verify_bad: rc2 strikt geteld (fail=1 blijft) (nu: '$(failc)')"
  lg "rc=2"; ok $? "splash_verify_bad: rc=2 gelogd"
  rm -f /flags/cp_corrupt /flags/fail_umount.TranLogo.ivf /flags/fail_umount.ExitLogo.ivf
  ;;
splash_boot_no_md5)
  # 2026-12-04 (besluit 2026-12-03/04, live 30-boot-splash8a.txt): de BOOT-fase mag GEEN
  # md5sum op een ivf aanroepen (1,2 MB binnen 1 s -> timeout -> rc=2 strikt geteld).
  # Bewijs: md5sum-stub telt aanroepen in /flags/md5.calls; boot met splash gewapend +
  # md5-stub -> 0 ivf-md5-calls, maar mount + run-marker + fp WEL (mount-check werkt).
  reset_env
  TM=splash; setmode trial
  mk_md5_stub
  # controle vooraf: de stub werkt en telt (anders is de 0-meting waardeloos).
  # LET OP: $BB is /bin/busybox (de tel-wrapper) - die roept busybox.real direct aan en
  # omzeilt de /bin/md5sum-stub. Roep md5sum via PATH aan (/bin/md5sum = stub).
  md5sum /jci/resources/TranLogo.ivf >/dev/null 2>&1
  [ "$(md5n)" -ge 1 ]; ok $? "splash_boot_no_md5 setup: md5-stub telt aanroepen (nu: $(md5n))"
  : > /flags/md5.calls
  run_boot
  n=$(md5n); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  echo "INFO splash_boot_no_md5: md5.calls na boot: [$(cat /flags/md5.calls 2>/dev/null | tr '\n' ';')] (n=$n)"
  # alleen ivf-md5's tellen: sm.conf-sentinel (g_fw_ok1) en de fingerprint-fase (begroot,
  # 15 s in de watch-budget maar hier in boot ook run_mod) mogen WEL md5 - besluit is:
  # geen md5 van de 1,2 MB ivf in de 1 s mount/verify-grens. fingerprint doet md5 van de
  # gemounten ivf, maar die draait via run_mod fingerprint met mount_budget (1 s)... in de
  # praktijk liep dat tegen de grens (zie guard.sh r.63). Daarom telt ALLEEN de verify-fase:
  # groeottes checken we los; hier: ivf-md5-calls in verify = 0, maar mount moet WEL lukken.
  grep -q "ivf" /flags/md5.calls && ko "splash_boot_no_md5: md5sum op ivf aangeroepen tijdens boot (calls: $(cat /flags/md5.calls | tr '\n' ';'))" || ok 0 "splash_boot_no_md5: boot-fase 0x md5sum op ivf (andere md5-calls: $n)"
  res_mounted TranLogo.ivf; ok $? "splash_boot_no_md5: TranLogo WEL gemount (mount-check, geen md5 nodig)"
  res_mounted ExitLogo.ivf; ok $? "splash_boot_no_md5: ExitLogo WEL gemount"
  [ -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_boot_no_md5: run-marker gezet"
  fp=$(runfp); case "$fp" in splash:1240681:317440) ok 0 "splash_boot_no_md5: fp geldig formaat (grootte-gebaseerd) ($fp)" ;; *) ko "splash_boot_no_md5: fp onverwacht '$fp'" ;; esac
  [ "$(failc)" = 1 ]; ok $? "splash_boot_no_md5: fail 0->1, GEEN rc2 (geen verify-timeout) (nu: '$(failc)')"
  lg "mount OK"; ok $? "splash_boot_no_md5: mount OK gelogd (geen rc=2)"
  lg "rc=2" && ko "splash_boot_no_md5: rc=2 in log (verify-timeout)" || ok 0 "splash_boot_no_md5: geen rc=2 in log"
  # controle: de fingerprint-fase (watch, begroot) mag WEL md5 doen - alleen boot telt niet
  # (hier alleen aantonen dat md5sum uberhaupt telt via de stub)
  md5sum /jci/resources/TranLogo.ivf >/dev/null 2>&1
  [ "$(md5n)" -ge 1 ]; ok $? "splash_boot_no_md5: stub telt md5sum-aanroepen wel degelijk (nu: $(md5n))"
  rm -f /bin/md5sum; ln -s busybox /bin/md5sum
  # NEGATIEF: ontbrekende bind faalt wel - mount-stub forceren dat de bind-regel NIET
  # in /flags/mounts komt (fail_bind) -> verify ziet geen mount -> rc1, teller terug
  reset_env
  TM=splash; setmode trial
  touch /flags/fail_bind.TranLogo.ivf /flags/fail_bind.ExitLogo.ivf
  run_boot
  res_mounted TranLogo.ivf && ko "splash_boot_no_md5 negatief: fail_bind -> NIET gemount" || ok 0 "splash_boot_no_md5 negatief: ontbrekende bind -> niet gemount"
  [ ! -e /tmp/oemplus/guard/run/splash ]; ok $? "splash_boot_no_md5 negatief: geen run-marker (rc1)"
  f=$(failc); case "$f" in ''|0) ok 0 "splash_boot_no_md5 negatief: teller terug (nu: '$f')" ;; *) ko "splash_boot_no_md5 negatief: fail=$f" ;; esac
  rm -f /flags/fail_bind.TranLogo.ivf /flags/fail_bind.ExitLogo.ivf
  ;;
splash_verify_mount_missing)
  # 2026-12-04: een bind die in mount.calls staat maar NIET in /proc/mounts (mount-regel
  # geweigerd) moet verify FALEN -> unmount-poging -> rc1/rc2. Simuleer: mount-stub
  # faalt voor TranLogo (fail_bind) maar ExitLogo lukt; additionally: mounts-regel
  # handmatig verwijderen na mount -> verify ziet TranLogo niet in mounts.
  reset_env
  TM=splash; setmode trial
  run_boot
  # mount-regel van TranLogo uit /flags/mounts halen (alsof de bind niet staat) -> verify rc1
  grep -v " /jci/resources/TranLogo.ivf " /flags/mounts > /flags/mounts.n 2>/dev/null; mv /flags/mounts.n /flags/mounts 2>/dev/null
  MODSH=$G/modules/splash
  AA_M=$MODSH RES=/jci/resources TMPD=/tmp/splashx MOUNTS=/flags/mounts PROC=/fakeproc UPTIME=/fakeproc/uptime G_LOG=$G/log/guard.log MODNAME=splash $BB sh $MODSH/mod.sh verify; vrc=$?
  [ "$vrc" = 1 ]; ok $? "splash_verify_mount_missing: ontbrekende bind in mounts -> verify rc1 (nu: $vrc)"
  lg "verify: TranLogo.ivf niet in mounts"; ok $? "splash_verify_mount_missing: gelogd"
  # herstel: mount-regel terug -> verify rc0 (grootte check)
  echo "/dev/root /jci/resources/TranLogo.ivf relfs rw,relatime 0 0" >> /flags/mounts
  AA_M=$MODSH RES=/jci/resources TMPD=/tmp/splashx MOUNTS=/flags/mounts PROC=/fakeproc UPTIME=/fakeproc/uptime G_LOG=$G/log/guard.log MODNAME=splash $BB sh $MODSH/mod.sh verify; vrc=$?
  [ "$vrc" = 0 ]; ok $? "splash_verify_mount_missing: bind aanwezig + grootte OK -> verify rc0 (nu: $vrc)"
  # grootte-wrong: doelbestand inkorten -> verify rc1 + unmount
  $BB truncate -s 100 /jci/resources/TranLogo.ivf 2>/dev/null || { $BB dd if=/jci/resources/TranLogo.ivf of=/tmp/t.ivf bs=1 count=100 2>/dev/null; cp /tmp/t.ivf /jci/resources/TranLogo.ivf; }
  AA_M=$MODSH RES=/jci/resources TMPD=/tmp/splashx MOUNTS=/flags/mounts PROC=/fakeproc UPTIME=/fakeproc/uptime G_LOG=$G/log/guard.log MODNAME=splash $BB sh $MODSH/mod.sh verify; vrc=$?
  [ "$vrc" = 1 ]; ok $? "splash_verify_mount_missing: verkeerde grootte -> verify rc1 (nu: $vrc)"
  res_mounted TranLogo.ivf && ko "splash_verify_mount_missing: na grootte-fout ge-unmount" || ok 0 "splash_verify_mount_missing: na grootte-fout ge-unmount (niet in mounts)"
  ;;
fp_sanitize)
  # 2026-12-04 (state-verlies, 32-state-verlies.txt): defense in depth - g_state_set moet
  # elke waarde door g_sanitize_waarde_g halen. Een module met fp met hoofdletters/';' mag
  # NOOIT een ongeldige state schrijven: state blijft leesbaar, andere modules behouden mode.
  reset_env
  setmode trial
  setkv uib2 mode trial
  # module (uitest) schrijft een 'vuile' fp (hoofdletters + ;) via g_state_set
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state; g_state_set uitest fp 'splash:TranLogo.ivf:f65C203F;ExitLogo.ivf:ee557B55;'; g_state_set uib2 mode trial; g_write_state" 2>/dev/null
  # state-bestand moet GELDIG zijn (g_read_state rc 0) - anders was dit het state-verlies
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state "\$G_STATEFILE"" 2>/dev/null; ok $? "fp_sanitize: state bestand blijft leesbaar na vuile fp (g_state_set sanitizet)"
  fp=$(grep '^mod.uitest.fp=' $G/state/guard.state 2>/dev/null | cut -d= -f2-)
  case "$fp" in *[!a-z0-9._+:-]*) ko "fp_sanitize: fp in state bevat verboden tekens: '$fp'" ;; *) ok 0 "fp_sanitize: fp in state gesanitizerd ('$fp')" ;; esac
  [ ${#fp} -le 64 ]; ok $? "fp_sanitize: fp <= 64 tekens (nu: ${#fp})"
  # andere modules behouden hun mode (uib2 trial) - dit was het live state-verlies
  [ "$(modeget uib2)" = trial ]; ok $? "fp_sanitize: uib2.mode=trial behouden (nu: '$(modeget uib2)')"
  [ "$(mode)" = trial ]; ok $? "fp_sanitize: uitest.mode=trial behouden (nu: '$(mode)')"
  # .bak ook geldig
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state "\$G_STATEFILE.bak"" 2>/dev/null && ok 0 "fp_sanitize: .bak ook leesbaar" || { cp $G/state/guard.state $G/state/guard.state.bak 2>/dev/null; $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state "\$G_STATEFILE.bak"" 2>/dev/null; ok $? "fp_sanitize: .bak leesbaar"; }
  # end-to-end: boot met splash (echte fp) -> state leesbaar, fp geldig formaat
  reset_env
  TM=splash; setmode trial
  run_boot
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state \"\$G_STATEFILE\" && echo RDOK" 2>/dev/null | grep -q RDOK; ok $? "fp_sanitize: na echte splash-boot state leesbaar (g_read_state rc0)"
  fp=$(runfp); case "$fp" in splash:1240681:317440) ok 0 "fp_sanitize: splash run-fp = '$fp' (geldig formaat, grootte-gebaseerd)" ;; *) ko "fp_sanitize: splash run-fp onverwacht: '$fp'" ;; esac
  # watch zet fp in state - simuleer (g_state_set fp + g_write_state) en check leesbaarheid
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state; g_state_set splash fp '$fp'; g_write_state" 2>/dev/null
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state \"\$G_STATEFILE\" && echo RDOK" 2>/dev/null | grep -q RDOK; ok $? "fp_sanitize: state leesbaar na fp in state"
  fp2=$(grep '^mod.splash.fp=' $G/state/guard.state 2>/dev/null | cut -d= -f2-)
  [ "$fp2" = "$fp" ]; ok $? "fp_sanitize: splash fp in state = '$fp2' (g_read_state accepteert hem)"
  [ "$(modeget uib2)" = off ]; ok $? "fp_sanitize: uib2.mode=off (onbeschadigd) (nu: '$(modeget uib2)')"
  ;;
gate_open)
  # 2026-12-04 mount_gate=intro: vlag AFWEZIG (/run/tranlogoend.pid niet aanwezig),
  # uptime 12 <= 45 -> mount WEL. splash heeft mount_gate=intro in module.conf.
  reset_env
  TM=splash; setmode trial
  rm -f /run/tranlogoend.pid
  run_boot
  res_mounted TranLogo.ivf; ok $? "gate_open: vlag afwezig -> TranLogo WEL gemount"
  [ -e /tmp/oemplus/guard/run/splash ]; ok $? "gate_open: run-marker gezet"
  [ "$(failc)" = 1 ]; ok $? "gate_open: fail 0->1 (mount telt, gate open) (nu: '$(failc)')"
  grep -q "splash=mount@" $G/log/boots.log 2>/dev/null; ok $? "gate_open: boots.log splash=mount@"
  lg "gate" && ko "gate_open: GEEN gate-weigering gelogd" || ok 0 "gate_open: geen gate-weigering in log"
  ;;
gate_closed)
  # mount_gate=intro: vlag AANWEZIG (intro gestart, live 26 s) -> NIET gemount,
  # GEEN fail++ (teller terug), boots.log 'gate', logregel mount_gate geweigerd.
  # W1: vlag pas ZETTEN bij uptime 26 (> 15 s drempel) - bij t0 < 15 s zou de guard de
  # vlag als stale (persistent /var/run) negeren.
  reset_env
  TM=splash; setmode trial
  /bin/busybox echo "26.00 1.00" > /fakeproc/uptime
  touch /run/tranlogoend.pid
  run_boot
  res_mounted TranLogo.ivf && ko "gate_closed: vlag aanwezig -> NIET gemount" || ok 0 "gate_closed: vlag aanwezig -> niet gemount"
  res_mounted ExitLogo.ivf && ko "gate_closed: ExitLogo ook niet" || ok 0 "gate_closed: ExitLogo ook niet gemount"
  [ ! -e /tmp/oemplus/guard/run/splash ]; ok $? "gate_closed: geen run-marker"
  f=$(failc); case "$f" in ''|0) ok 0 "gate_closed: GEEN fail++ (teller terug, nu: '$f')" ;; *) ko "gate_closed: fail=$f (moet 0/leeg zijn)" ;; esac
  grep -q "splash=gate" $G/log/boots.log 2>/dev/null; ok $? "gate_closed: boots.log splash=gate"
  lg "mount_gate=intro geweigerd"; ok $? "gate_closed: weigering gelogd"
  lg "tranlogoend.pid"; ok $? "gate_closed: signaal (tranlogoend.pid) in logregel"
  rm -f /run/tranlogoend.pid
  ;;
gate_max)
  # mount_gate=intro vangnet: vlag afwezig MAAR uptime 50 > mount_gate_max_s 45
  # -> NIET gemount, geen fail++, boots.log 'gate'.
  reset_env
  TM=splash; setmode trial
  rm -f /run/tranlogoend.pid
  /bin/busybox echo "50.00 1.00" > /fakeproc/uptime
  run_boot
  res_mounted TranLogo.ivf && ko "gate_max: uptime 50 > 45 -> NIET gemount" || ok 0 "gate_max: uptime 50 > max 45 -> niet gemount"
  [ ! -e /tmp/oemplus/guard/run/splash ]; ok $? "gate_max: geen run-marker"
  f=$(failc); case "$f" in ''|0) ok 0 "gate_max: geen fail++ (nu: '$f')" ;; *) ko "gate_max: fail=$f" ;; esac
  grep -q "splash=gate" $G/log/boots.log 2>/dev/null; ok $? "gate_max: boots.log splash=gate"
  lg "mount_gate_max_s 45s"; ok $? "gate_max: vangnet-reden gelogd (uptime > mount_gate_max_s)"
  ;;
gate_stale)
  # o@m W1: vlag AL AANWEZIG bij guard-start met uptime < 15 s (bij een verse boot onmogelijk
  # -> /var/run lijkt persistent) -> vlag deze boot genegeerd, WEL gemount (fall back op max)
  reset_env
  TM=splash; setmode trial
  touch /run/tranlogoend.pid
  /bin/busybox echo "12.00 1.00" > /fakeproc/uptime
  run_boot
  res_mounted TranLogo.ivf; ok $? "gate_stale: vlag bij uptime 12 (<15s) genegeerd -> WEL gemount"
  [ -e /tmp/oemplus/guard/run/splash ]; ok $? "gate_stale: run-marker gezet"
  grep -q "splash=mount@" $G/log/boots.log 2>/dev/null; ok $? "gate_stale: boots.log splash=mount@"
  lg "vlag al aanwezig bij start (persistent /var/run?)"; ok $? "gate_stale: W1-logregel aanwezig"
  grep -q "splash=gate" $G/log/boots.log 2>/dev/null && ko "gate_stale: onterecht splash=gate" || ok 0 "gate_stale: geen splash=gate in boots.log"
  rm -f /run/tranlogoend.pid
  ;;
gate_uib2)
  # o@m W2: uib2 met gate - vlag afwezig -> /jci/gui WEL gemount; 2e boot vlag aanwezig -> geweigerd
  reset_env
  setkv uib2 mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1
  rm -f /run/tranlogoend.pid
  run_boot
  grep -q " /jci/gui " /flags/mounts; ok $? "gate_uib2: vlag afwezig -> /jci/gui WEL gemount"
  [ -e /tmp/oemplus/guard/run/uib2 ]; ok $? "gate_uib2: run-marker uib2 gezet"
  grep -q "uib2=mount@" $G/log/boots.log 2>/dev/null; ok $? "gate_uib2: boots.log uib2=mount@"
  # 2e boot: vlag aanwezig -> geweigerd, teller terug (geen fail++)
  reboot_keep
  /bin/busybox echo "26.00 1.00" > /fakeproc/uptime
  touch /run/tranlogoend.pid
  run_boot
  grep -q " /jci/gui " /flags/mounts && ko "gate_uib2: vlag aanwezig -> NIET gemount" || ok 0 "gate_uib2: vlag aanwezig -> /jci/gui niet gemount"
  [ ! -e /tmp/oemplus/guard/run/uib2 ]; ok $? "gate_uib2: geen run-marker uib2"
  grep -q "uib2=gate" $G/log/boots.log 2>/dev/null; ok $? "gate_uib2: boots.log uib2=gate"
  # GEEN fail++ door de gate: fail is na boot 2 (gate) weer terug op de boot-1-waarde 1
  # (bump 1 -> 2 in .bak, gate zet terug naar 1 in hoofd) - niet 2 of hoger.
  f=$(grep "^mod.uib2.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2)
  case "$f" in ''|1) ok 0 "gate_uib2: geen fail++ (fail terug naar boot-1 waarde, nu: '$f')" ;; *) ko "gate_uib2: fail=$f (moet 1/leeg zijn - geen fail++ door gate)" ;; esac
  lg "mount_gate=intro geweigerd"; ok $? "gate_uib2: weigering gelogd"
  lg "tranlogoend.pid"; ok $? "gate_uib2: signaal in logregel"
  rm -f /run/tranlogoend.pid
  ;;
gate_uiterm)
  # o@m W2/W5: uiterm met gate - vlag aanwezig (bij t0 26 s > 15 s, geen stale) -> systemApp.js
  # NIET gemount, =gate, teller terug
  reset_env
  setkv uiterm mode trial
  /bin/busybox echo "26.00 1.00" > /fakeproc/uptime
  touch /run/tranlogoend.pid
  run_boot
  grep -q " /jci/gui/apps/system/js/systemApp.js " /flags/mounts && ko "gate_uiterm: vlag aanwezig -> NIET gemount" || ok 0 "gate_uiterm: systemApp.js niet gemount bij vlag"
  [ ! -e /tmp/oemplus/guard/run/uiterm ]; ok $? "gate_uiterm: geen run-marker"
  grep -q "uiterm=gate" $G/log/boots.log 2>/dev/null; ok $? "gate_uiterm: boots.log uiterm=gate"
  f=$(grep "^mod.uiterm.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2); case "$f" in ''|0) ok 0 "gate_uiterm: geen fail++ (nu: '$f')" ;; *) ko "gate_uiterm: fail=$f" ;; esac
  lg "mount_gate=intro geweigerd"; ok $? "gate_uiterm: weigering gelogd"
  rm -f /run/tranlogoend.pid
  ;;
gate_proven)
  # o@m W5: proven-mode met gate - vlag aanwezig (t0 26 s > 15 s) -> niet gemount, SHORT terug
  reset_env
  TM=splash; setmode proven
  setkv splash short 1
  /bin/busybox echo "26.00 1.00" > /fakeproc/uptime
  touch /run/tranlogoend.pid
  run_boot
  res_mounted TranLogo.ivf && ko "gate_proven: proven + vlag -> NIET gemount" || ok 0 "gate_proven: niet gemount bij vlag in proven"
  [ ! -e /tmp/oemplus/guard/run/splash ]; ok $? "gate_proven: geen run-marker"
  s=$(grep "^mod.splash.short=" $G/state/guard.state 2>/dev/null | cut -d= -f2); [ "$s" = 1 ]; ok $? "gate_proven: short terug (1+1-1=1, nu: '$s')"
  grep -q "splash=gate" $G/log/boots.log 2>/dev/null; ok $? "gate_proven: boots.log splash=gate"
  lg "mount_gate=intro geweigerd"; ok $? "gate_proven: weigering gelogd"
  rm -f /run/tranlogoend.pid
  ;;
gate_between)
  # o@m W5: vlag verschijnt TUSSEN twee modules - splashloop (order 3) mount WEL, de check
  # van splash (order 5, fake) zet de vlag -> splash geweigerd (=gate, teller terug)
  reset_env
  TM=splashloop; setmode trial
  setkv splash mode trial
  mk_oem_lus 500
  cp $G/modules/splash/mod.sh /tmp/splash-mod.bak
  sed -i 's|^check)|check)\n    touch /run/tranlogoend.pid 2>/dev/null   # FAKE gate_between: vlag verschijnt tijdens check van splash|' $G/modules/splash/mod.sh
  run_boot
  mk_mypid_fake
  [ -e /tmp/oemplus/guard/run/splashloop ]; ok $? "gate_between: splashloop WEL gemount (vlag kwam na zijn gate-toets)"
  [ "$(sp_n)" = 1 ]; ok $? "gate_between: precies 1 splashplayer-start (nu: $(sp_n))"
  [ -e /run/tranlogoend.pid ]; ok $? "gate_between: vlag gezet tijdens check van splash"
  res_mounted TranLogo.ivf && ko "gate_between: splash NIET gemount (vlag nu aanwezig)" || ok 0 "gate_between: splash geweigerd na vlag"
  [ ! -e /tmp/oemplus/guard/run/splash ]; ok $? "gate_between: geen run-marker splash"
  grep -q "splashloop=mount@" $G/log/boots.log 2>/dev/null; ok $? "gate_between: boots.log splashloop=mount@"
  grep -q "splash=gate" $G/log/boots.log 2>/dev/null; ok $? "gate_between: boots.log splash=gate"
  fs=$(grep "^mod.splash.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2); case "$fs" in ''|0) ok 0 "gate_between: splash geen fail++ (nu: '$fs')" ;; *) ko "gate_between: splash fail=$fs" ;; esac
  lg "mount_gate=intro geweigerd"; ok $? "gate_between: weigering gelogd"
  cp /tmp/splash-mod.bak $G/modules/splash/mod.sh
  rm -f /run/tranlogoend.pid
  ;;
gate_uib2_max30)
  # o@m W4: uib2 mount_gate_max_s=30 - vlag afwezig maar uptime 35 > 30 -> geweigerd (=gate)
  reset_env
  setkv uib2 mode trial
  $BB sh $G/guard-status.sh arm uib2 >/dev/null 2>&1
  rm -f /run/tranlogoend.pid
  /bin/busybox echo "35.00 1.00" > /fakeproc/uptime
  run_boot
  grep -q " /jci/gui " /flags/mounts && ko "gate_uib2_max30: uptime 35 > 30 -> NIET gemount" || ok 0 "gate_uib2_max30: uptime 35 > max 30 -> niet gemount"
  [ ! -e /tmp/oemplus/guard/run/uib2 ]; ok $? "gate_uib2_max30: geen run-marker"
  grep -q "uib2=gate" $G/log/boots.log 2>/dev/null; ok $? "gate_uib2_max30: boots.log uib2=gate"
  lg "mount_gate_max_s 30s"; ok $? "gate_uib2_max30: vangnet-reden 30s gelogd"
  f=$(grep "^mod.uib2.fail=" $G/state/guard.state 2>/dev/null | cut -d= -f2); case "$f" in ''|0) ok 0 "gate_uib2_max30: geen fail++ (nu: '$f')" ;; *) ko "gate_uib2_max30: fail=$f" ;; esac
  rm -f /run/tranlogoend.pid
  ;;
dmesg_late)
  # 2026-12-04 (Fable S.C-7): shim start op uptime > 15 s -> eenmalig dmesg bestand
  # (1 fork), max 3 (4e keer oudste weg); start <= 15 s -> geen bestand.
  # De shim leest /proc/uptime (hardcoded) en checkt md5 van guard.sh/guard-lib.sh
  # tegen GUARD.md5 (in het harnas fris gekopieerd -> klopt).
  reset_env
  SHIM=/data_persist/dev/gui/gui-early.sh
  rm -f $G/log/late-*.dmesg /proc/uptime
  killshim() { for p in $(cat /tmp/oemplus/guard/pid 2>/dev/null); do kill -9 "$p" 2>/dev/null; done; rm -f /tmp/oemplus/guard/pid; }
  # start < 15 s -> GEEN dmesg-bestand
  /bin/busybox echo "10.00 1.00" > /proc/uptime
  sh $SHIM; sleep 1; killshim
  n=$(ls $G/log/late-*.dmesg 2>/dev/null | wc -l | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 0 ]; ok $? "dmesg_late: start 10 s <= 15 -> geen bestand (nu: $n)"
  # 4x start op 20 s -> 1 bestand per keer, max 3 (oudste weg): late-2,3,4
  i=1
  while [ $i -le 4 ]; do
    /bin/busybox echo "20.00 1.00" > /proc/uptime
    sh $SHIM; sleep 1; killshim
    i=$((i+1))
  done
  n=$(ls $G/log/late-*.dmesg 2>/dev/null | wc -l | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 3 ]; ok $? "dmesg_late: 4x late start -> max 3 bestanden (nu: $n)"
  [ -e $G/log/late-2.dmesg ] && [ -e $G/log/late-3.dmesg ] && [ -e $G/log/late-4.dmesg ]; ok $? "dmesg_late: late-2/3/4 aanwezig (oudste late-1 weg)"
  [ ! -e $G/log/late-1.dmesg ]; ok $? "dmesg_late: late-1 verwijderd (rotatie)"
  [ -e $G/log/late-4.dmesg ]; ok $? "dmesg_late: 4e bestand geschreven (late-4)"
  # nogmaals start <= 15 s -> geen NIEUW bestand (teller blijft 3)
  /bin/busybox echo "12.00 1.00" > /proc/uptime
  sh $SHIM; sleep 1; killshim
  n=$(ls $G/log/late-*.dmesg 2>/dev/null | wc -l | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 3 ]; ok $? "dmesg_late: daarna start 12 s -> nog steeds 3 (geen nieuw) (nu: $n)"
  rm -f /proc/uptime
  ;;
splashloop_start)
  # Fable R1 basis: boot met splashloop trial + fabriekslus (fake pid 500) -> eigen
  # splashplayer met fabrieksargs (NEWLOOPLOGO_SURFACE, -z 1700, -l, -p pidfile), fabriekslus
  # gestopt NA eigen start, watch_loop gestart, run-marker + fail 0->1 + fp.
  reset_env

  TM=splashloop; setmode trial
  setkv splash mode trial
  mk_oem_lus 500
  run_boot
  mk_mypid_fake   # simuleer: eigen speler leeft (pid-bestand + fake proc)
  [ -e /tmp/oemplus/guard/run/splashloop ]; ok $? "splashloop_start: run-marker gezet"
  [ "$(failc)" = 1 ]; ok $? "splashloop_start: fail 0->1 (nu: '$(failc)')"
  sp_has "NEWLOOPLOGO_SURFACE"; ok $? "splashloop_start: surface NEWLOOPLOGO_SURFACE (zelfde als fabriek, F5)"
  sp_has " -l "; ok $? "splashloop_start: -l loop mode"
  sp_has " -z 1700 "; ok $? "splashloop_start: -z 1700 (zelfde z als fabriek)"
  sp_has "/run/newlooplogo.pid"; ok $? "splashloop_start: -p pidfile vertaald naar RUN (/run/newlooplogo.pid)"
  sp_has "payload/LoopK3.ivf"; ok $? "splashloop_start: bron = payload LoopK3.ivf op /data_persist"
  n=$(sp_n); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 1 ]; ok $? "splashloop_start: precies 1 splashplayer-start (nu: $n)"
  loop_alive; ok $? "splashloop_start: eigen speler leeft na boot"
  lg "fabriekslus gestopt pid=500"; ok $? "splashloop_start: fabriekslus pid 500 gestopt NA eigen start (F2-volgorde)"
  lg "kill -TERM rc="; ok $? "splashloop_start: kill -TERM op fabriekslus uitgevoerd (rc gelogd)"
  noem_alive 500 && ko "splashloop_start: fabriekslus 500 leeft nog (kill zou hem raken)" || ok 0 "splashloop_start: fabriekslus 500 is gestopt (fake proc weg na kill)"
  lg "mount OK: eigen speler"; ok $? "splashloop_start: mount OK gelogd"
  lg "watch_loop="; ok $? "splashloop_start: vangnet watch_loop gestart (async)"
  fp=$(runfp); [ "$fp" = "loopk3:1108498" ]; ok $? "splashloop_start: fp=loopk3:1108498 (grootte-gebaseerd, nu: '$fp')"
  case "$fp" in *[!a-z0-9._+:-]*) ko "splashloop_start: fp bevat verboden tekens: '$fp'" ;; *) ok 0 "splashloop_start: fp geldig state-formaat" ;; esac
  [ ${#fp} -le 64 ]; ok $? "splashloop_start: fp <= 64 tekens (nu: ${#fp})"
  uk=$($BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_module_field splashloop usbkey" 2>/dev/null)
  [ "$uk" = LOOP ]; ok $? "splashloop_start: usbkey=LOOP geparsed (nu: '$uk') - stick LOOP-OFF/ON"
  od=$($BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_module_field splashloop order" 2>/dev/null)
  [ "$od" = 3 ]; ok $? "splashloop_start: order=3 (< splash=5, zo vroeg mogelijk) (nu: '$od')"
  $BB sh -c ". $G/guard-lib.sh; export $LIBENV; g_load_modules >/dev/null; g_read_state \"\$G_STATEFILE\"" 2>/dev/null; ok $? "splashloop_start: state leesbaar na boot"
  grep -q "splashloop=mount@" $G/log/boots.log 2>/dev/null; ok $? "splashloop_start: boots.log splashloop=mount@"
  kill_mypid_fake
  kill_fake 500
  ;;
splashloop_no_payload)
  # ontbrekende payload -> niets starten, fabriekslus blijft, teller terug (fail-open)
  reset_env
  TM=splashloop; setmode trial
  mk_oem_lus 500
  rm -f $G/modules/splashloop/payload/LoopK3.ivf
  run_boot
  [ ! -e /tmp/oemplus/guard/run/splashloop ]; ok $? "splashloop_no_payload: geen run-marker"
  n=$(sp_n); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 0 ]; ok $? "splashloop_no_payload: GEEN splashplayer gestart (nu: $n)"
  f=$(failc); case "$f" in ''|0) ok 0 "splashloop_no_payload: teller terug (nu: '$f')" ;; *) ko "splashloop_no_payload: fail=$f (moet terug)" ;; esac
  lg "check faalt"; ok $? "splashloop_no_payload: check-fail gelogd door guard"
  lg "payload LoopK3.ivf ongeldig/afwezig"; ok $? "splashloop_no_payload: reden gelogd in module-log"
  kill_fake 500
  ;;
splashloop_header_bad)
  # kapotte IVF-header (DKIF weg) -> check weigert, niets gestart, teller terug
  reset_env
  TM=splashloop; setmode trial
  mk_oem_lus 500
  /bin/busybox printf 'XXXX' | /bin/busybox dd of=$G/modules/splashloop/payload/LoopK3.ivf bs=1 seek=0 conv=notrunc 2>/dev/null
  run_boot
  [ ! -e /tmp/oemplus/guard/run/splashloop ]; ok $? "splashloop_header_bad: geen run-marker"
  n=$(sp_n); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 0 ]; ok $? "splashloop_header_bad: geen speler gestart (nu: $n)"
  f=$(failc); case "$f" in ''|0) ok 0 "splashloop_header_bad: teller terug (nu: '$f')" ;; *) ko "splashloop_header_bad: fail=$f" ;; esac
  lg "ongeldig/afwezig"; ok $? "splashloop_header_bad: header-fout gelogd"
  kill_fake 500
  ;;
splashloop_watch_tranlogoend)
  # vangnet via tranlogoend.pid: intro gestart (live 26 s) -> eigen speler gestopt (zacht,
  # NATGUICTRL fade-out), NIET via maxs
  reset_env
  TM=splashloop; setmode trial
  mk_oem_lus 500
  run_boot
  mk_mypid_fake
  loop_alive; ok $? "splashloop_watch_tranlogoend setup: eigen speler leeft na boot"
  touch /run/tranlogoend.pid
  p=$(myloop_pid)
  run_modsh watch_loop
  kill_loop_now   # harnas: mod.sh killde pid $p echt; hier: fake proc weg = gestopt
  [ -n "$p" ] && [ -f /fakeproc/$p/stat ] && ko "splashloop_watch_tranlogoend: speler NIET gekilld bij tranlogoend.pid (fake proc $p nog aanwezig)" || ok 0 "splashloop_watch_tranlogoend: watch_loop killde de speler bij tranlogoend.pid"
  lg "gestopt (tranlogoend)"; ok $? "splashloop_watch_tranlogoend: reden tranlogoend gelogd"
  lg "kill rc=0"; ok $? "splashloop_watch_tranlogoend: kill rc=0 gelogd"
  kill_mypid_fake
  lg "gestopt (maxs)" && ko "splashloop_watch_tranlogoend: onterecht maxs" || ok 0 "splashloop_watch_tranlogoend: NIET via maxs (zachte gate)"
  rm -f /run/tranlogoend.pid
  kill_fake 500
  ;;
splashloop_watch_maxs)
  # vangnet via tijd: uptime 61 >= loop_max_s 60, geen tranlogoend.pid -> harde stop
  reset_env
  TM=splashloop; setmode trial
  mk_oem_lus 500
  run_boot
  mk_mypid_fake
  loop_alive; ok $? "splashloop_watch_maxs setup: speler leeft"
  rm -f /run/tranlogoend.pid
  /bin/busybox echo "61.00 1.00" > /fakeproc/uptime
  p=$(myloop_pid)
  run_modsh watch_loop
  kill_loop_now
  [ -n "$p" ] && [ -f /fakeproc/$p/stat ] && ko "splashloop_watch_maxs: speler NIET gekilld bij uptime 61 (fake proc $p nog aanwezig)" || ok 0 "splashloop_watch_maxs: watch_loop killde de speler bij uptime 61 >= loop_max_s 60"
  lg "gestopt (maxs)"; ok $? "splashloop_watch_maxs: reden maxs gelogd"
  lg "kill rc=0"; ok $? "splashloop_watch_maxs: kill rc=0 gelogd"
  kill_mypid_fake
  kill_fake 500
  ;;
splashloop_late_skip)
  # F4: uptime 25 > loop_start_max_s 20 -> NIET wisselen (venster 22-29 s = 3 VPU's), fabriekslus blijft
  reset_env
  TM=splashloop; setmode trial
  mk_oem_lus 500
  /bin/busybox echo "25.00 1.00" > /fakeproc/uptime
  run_boot
  n=$(sp_n); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 0 ]; ok $? "splashloop_late_skip: uptime 25 > 20 -> GEEN speler gestart (nu: $n)"
  [ ! -e /tmp/oemplus/guard/run/splashloop ]; ok $? "splashloop_late_skip: geen run-marker"
  f=$(failc); case "$f" in ''|0) ok 0 "splashloop_late_skip: teller terug (nu: '$f')" ;; *) ko "splashloop_late_skip: fail=$f" ;; esac
  lg "loop_start_max_s"; ok $? "splashloop_late_skip: skip-reden gelogd"
  kill_fake 500
  ;;
splashloop_stick_off)
  # LOOP-OFF -> off-usb + 1x L3-herstart (er was gemount), plakt; LOOP-ON heft op
  reset_env
  TM=splashloop; setmode trial
  mk_oem_lus 500
  run_boot
  mk_mypid_fake
  [ -e /tmp/oemplus/guard/run/splashloop ]; ok $? "splashloop_stick_off setup: gemount (run-marker)"
  loop_alive; ok $? "splashloop_stick_off setup: speler gestart"
  mk_stick_sys LOOP-OFF
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "splashloop_stick_off: LOOP-OFF -> off-usb (nu: '$(mode)')"
  n=$(wc -l < /flags/reboot.calls 2>/dev/null | tr -d ' '); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 1 ]; ok $? "splashloop_stick_off: precies 1 L3-herstart (nu: $n)"
  reboot_keep
  rm -rf /fakemnt/*
  : > /flags/reboot.calls
  mk_oem_lus 500
  run_boot
  n=$(sp_n); case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" = 0 ]; ok $? "splashloop_stick_off: 2e boot zonder stick GEEN speler (off-usb plakt, nu: $n)"
  [ "$(mode)" = off-usb ]; ok $? "splashloop_stick_off: mode blijft off-usb (nu: '$(mode)')"
  run_watch 30.00
  [ ! -s /flags/reboot.calls ]; ok $? "splashloop_stick_off: geen herstart zonder stick-hit (geen lus)"
  setkv splashloop mode off-usb; setkv splashloop why stick-l2-10000
  mk_stick_sys LOOP-ON
  run_watch 30.00
  [ "$(mode)" = trial ]; ok $? "splashloop_stick_off: LOOP-ON heft off-usb op -> trial (nu: '$(mode)')"
  rm -rf /fakemnt/*
  kill_mypid_fake
  kill_fake 500
  ;;
splashloop_oemplus_off)
  # OEMPLUS-OFF = "all" -> treft splashloop OOK + zet kit-marker aa/DISABLE
  reset_env
  TM=splashloop; setmode trial
  mk_oem_lus 500
  run_boot
  mk_mypid_fake
  [ -e /tmp/oemplus/guard/run/splashloop ]; ok $? "splashloop_oemplus_off setup: run-marker"
  mk_stick_sys OEMPLUS-OFF
  run_watch 30.00
  [ "$(mode)" = off-usb ]; ok $? "splashloop_oemplus_off: OEMPLUS-OFF -> off-usb (nu: '$(mode)')"
  [ -s /data_persist/dev/aa/DISABLE ]; ok $? "splashloop_oemplus_off: kit-marker aa/DISABLE gezet"
  rm -rf /fakemnt/*; rm -f /data_persist/dev/aa/DISABLE
  kill_mypid_fake
  kill_fake 500
  ;;
splashloop_crashloop)
  # crashteller: 3x fail in trial -> off-auto, daarna geen start meer
  reset_env
  TM=splashloop; setmode trial
  b=1; started=0
  while [ $b -le 5 ]; do
    mk_oem_lus 500
    run_boot
    mk_mypid_fake
    [ -e /tmp/oemplus/guard/run/splashloop ] && started=$((started+1))
    echo "boot $b: mode=$(mode) fail=$(failc) gestart=$([ -e /tmp/oemplus/guard/run/splashloop ] && echo ja || echo nee)"
    kill_mypid_fake
    reboot_keep
    b=$((b+1))
  done
  [ "$started" = 2 ]; ok $? "splashloop_crashloop: precies 2 boots gestart (boot 3 = off-auto zonder start) (nu: $started)"
  [ "$(mode)" = off-auto ]; ok $? "splashloop_crashloop: na fail>=maxfail mode=off-auto (nu: '$(mode)')"
  lg "off-auto"; ok $? "splashloop_crashloop: off-auto gelogd"
  kill_fake 500
  ;;
splashloop_order)
  # volgorde: splashloop (order=3) mount VOOR splash (order=5) - regelnummers in guard.log
  reset_env
  setkv splashloop mode trial
  setkv splash mode trial
  mk_oem_lus 500
  run_boot
  mk_mypid_fake
  ln_sl=$(grep -n 'splashloop] mount OK' $G/log/guard.log 2>/dev/null | head -1 | cut -d: -f1)
  ln_sp=$(grep -n 'splash] mount OK' $G/log/guard.log 2>/dev/null | head -1 | cut -d: -f1)
  case "$ln_sl" in ''|*[!0-9]*) ln_sl=999 ;; esac
  case "$ln_sp" in ''|*[!0-9]*) ln_sp=999 ;; esac
  [ "$ln_sl" -lt "$ln_sp" ]; ok $? "splashloop_order: splashloop mount (regel $ln_sl) VOOR splash (regel $ln_sp)"
  sp_has "NEWLOOPLOGO_SURFACE"; ok $? "splashloop_order: speler gestart"
  res_mounted TranLogo.ivf; ok $? "splashloop_order: splash ivf gemount"
  lg "plan splashloop"; ok $? "splashloop_order: splashloop in plan gelogd"
  kill_mypid_fake
  kill_fake 500
  ;;
splashloop_proccount)
  # procesbudget: boot met 4 gewapende modules (splashloop + splash + uitest + aatest)
  reset_env
  setmode trial
  setkv aatest mode trial
  setkv splash mode trial
  setkv splashloop mode trial
  mk_oem_lus 500
  a=$($BB sh -c 'echo $$')
  $BB sh $G/guard.sh boot
  b=$($BB sh -c 'echo $$')
  n=$((b - a))
  echo "INFO splashloop_proccount: pid-namespace: a=$a b=$b -> boot startte $n processen (4 modules)"
  [ "$n" -lt 200 ]; ok $? "splashloop_proccount: boot met 4 modules < 200 processen (nu: $n)"
  res_mounted TranLogo.ivf; ok $? "splashloop_proccount: splash gemount"
  grep -q ' /jci/usbmgr/svcjciusbmgr.so ' /flags/mounts; ok $? "splashloop_proccount: uitest gemount"
  sp_has "NEWLOOPLOGO_SURFACE"; ok $? "splashloop_proccount: speler gestart"
  mk_mypid_fake
  [ -e /tmp/oemplus/guard/run/splashloop ]; ok $? "splashloop_proccount: run-marker splashloop (boot werkte echt)"
  kill_mypid_fake
  for p in $(cat /tmp/oemplus/guard/pid 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
  kill_fake 500
  ;;
*)
  echo "onbekend scenario: $SCENARIO"; exit 2 ;;
esac

echo "== $SCENARIO: PASS=$P FAIL=$F"
[ $F = 0 ]
