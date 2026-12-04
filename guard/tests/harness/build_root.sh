#!/bin/sh
# build_root.sh - bouw de bb119-chroot-root voor guard-v2 tests (HOST, raakt de CMU niet).
# Root: /tmp/guardv2-bb119/root met busybox 1.19.0 als /bin/* (sha256 geverifieerd),
# /sbin/{mount,umount,sync,mv,cp,reboot} stubs met faalinjectie via /flags,
# /data_persist/oemplus/guard = kopie van cmu/, /jci = mini-stock (usb_drivers.sh + sm.conf + doelen),
# /fakeproc, /fakesys, /fakedev, /fakemnt voor de G_* padvariabelen.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
CMU=$(cd "$HERE/../../cmu" && pwd)
BB=/tmp/rcmu-bb119/busybox
[ "$(sha256sum $BB | cut -d' ' -f1)" = 0d8564c5a85b0976eeed24afc99894e1b2a1d21d54bb5cb673c33f72b3743f8c ] || { echo "busybox 1.19.0 ontbreekt op $BB"; exit 1; }
R=${1:-/tmp/guardv2-bb119/root}     # doelpad als $1 (run-bb119-tests.sh bouwt een pristine template)
REPO=$(cd "$HERE/../../.." && pwd)   # the public repo root
rm -rf "$R"
mkdir -p "$R"
mkdir -p "$R/bin" "$R/sbin" "$R/dev" "$R/tmp" "$R/proc" "$R/sys" "$R/etc" \
         "$R/data_persist/oemplus" "$R/data_persist/dev/aa" \
         "$R/fakeproc" "$R/fakesys/usbstor" "$R/fakesys/block" "$R/fakedev" "$R/fakemnt" \
         "$R/run" "$R/jci/scripts" "$R/jci/sm" "$R/jci/usbmgr" "$R/jci/aapa" "$R/jci/resources" \
         "$R/tests" "$R/flags" "$R/stickfs"

# busybox als alle applets, MAAR via een tel-wrapper: elke externe aanroep (fork+exec van
# een applet) wordt geteld in /flags/procs.count -> scenario 'proccount' bewaakt het
# procesaantal van een boot (doel < 100, zie Fable top-5 #1).
cp $BB $R/bin/busybox.real
cat > $R/bin/busybox <<'EOS'
#!/bin/busybox.real
echo 1 >> /flags/procs.count 2>/dev/null
exec /bin/busybox.real "$@"
EOS
chmod +x $R/bin/busybox
for a in $($BB --list); do [ "$a" = busybox ] || ln -s busybox $R/bin/$a; done

# /bin/sh -> busybox ash (via de wrapper, net als elke andere applet)
ln -sf busybox $R/bin/sh

# ---- /jci mini-stock ---------------------------------------------------------------------------
# RONDE 2b: mini /jci/gui voor de UI-modules (uiterm mount systemApp.js; uib2 mount /jci/gui)
# RONDE 2c: mini-stock moet minstens index.html + systemApp.js bevatten (volledige boom)
mkdir -p $R/jci/gui/apps/system/js $R/jci/gui/apps/ecoenergy/oemplus
# SPLASH: mini /jci/resources with synthetic IVF stubs (valid DKIF/VP80/800x480 header,
# deterministic size) so the splash module can be tested in the harness without any
# factory files. Generate with: guard/tools/make-ivf-stub.sh (or any IVF writer).
mkdir -p $R/jci/resources
sh "$HERE/../tools/make-ivf-stub.sh" $R/jci/resources/TranLogo.ivf 1240681
sh "$HERE/../tools/make-ivf-stub.sh" $R/jci/resources/ExitLogo.ivf 317440
echo "<html>mini stock index.html v74</html>" > $R/jci/gui/index.html
# stock systemApp.js = de v74 md5 383d7e68... (gui-early v2 STOCK) - een synthetisch bestand
# met die md5 is niet te maken; in plaats daarvan: kopieer de ECHTE stock uit de v74 dump als
# die er is, anders een placeholder en de sentinel-md5 van uiterm aanpassen in het harnas.
if [ -f "$REPO/stock/v74/jci/gui/apps/system/js/systemApp.js" ]; then
    cp "$REPO/stock/v74/jci/gui/apps/system/js/systemApp.js" $R/jci/gui/apps/system/js/systemApp.js
else
    echo "// stock systemApp.js v74 placeholder" > $R/jci/gui/apps/system/js/systemApp.js
fi
# bewijsbestand voor uib2 (PROOF) in de stock-boom (mount_inject checkt dit NIET pre-mount,
# maar verify doet; in het harnas is /jci/gui zelf de "kopie" na een bind-mount)
echo "// OemplusInject.js stock placeholder" > $R/jci/gui/apps/ecoenergy/oemplus/OemplusInject.js
# usb_drivers.sh STOCK (a52bb423...) + de hookregel uit aa-install.sh er synthetisch in -> md5 cb2b3482...
cp "$REPO/stock/v74/jci/scripts/usb_drivers.sh" $R/jci/scripts/usb_drivers.sh
TAG='# MZD-AA-BUSPATCH'
TAGLINE="$TAG: aa-early.sh op achtergrond, max ~15 s gewacht (guarded, faalt open)"
HOOK='[ -f /data_persist/dev/aa/aa-early.sh ] && { /bin/sh /data_persist/dev/aa/aa-early.sh </dev/null >/dev/null 2>&1 & aa_p=$!; aa_i=0; while [ $aa_i -lt 15 ] && kill -0 $aa_p 2>/dev/null; do sleep 1; aa_i=$((aa_i + 1)); done; }'
awk -v tag="$TAGLINE" -v hook="$HOOK" '
    /^touch \/var\/run\/usb_driver_ready$/ { print tag; print hook }
    { print }
' "$REPO/stock/v74/jci/scripts/usb_drivers.sh" > $R/jci/scripts/usb_drivers.sh
cp "$REPO/stock/v74/sm.conf" $R/jci/sm/sm.conf
# stock .so's reconstrueren uit de GEPARKEERDE aa-payloads (1 byte terug) - cmu/modules/aa
# bestaat niet meer (besluit 2026-12-02); parked/modules-aa is de bron.
PARKED="$REPO/tests/fixtures/modules-aa"   # synthetic AA-module fixtures (no real binaries)
cp "$PARKED/payload/svcjciusbmgr.so.stub" $R/jci/usbmgr/svcjciusbmgr.so
printf '\012' | dd of=$R/jci/usbmgr/svcjciusbmgr.so bs=1 seek=$((0xbca27)) conv=notrunc 2>/dev/null
cp "$PARKED/payload/blmjciaapa.so.stub" $R/jci/aapa/blmjciaapa.so
printf '\001' | dd of=$R/jci/aapa/blmjciaapa.so bs=1 seek=$((0x653b4)) conv=notrunc 2>/dev/null
# md5 asserts (stock moet kloppen)
[ "$(md5sum $R/jci/usbmgr/svcjciusbmgr.so | cut -d' ' -f1)" = 413a2569b6528d11a00eb8773a60de80 ] || { echo "stock usbmgr md5 fout"; exit 1; }
[ "$(md5sum $R/jci/aapa/blmjciaapa.so | cut -d' ' -f1)" = 486628ae7b5be7c80527968a0b85ae38 ] || { echo "stock aapa md5 fout"; exit 1; }
[ "$(md5sum $R/jci/scripts/usb_drivers.sh | cut -d' ' -f1)" = cb2b34823582b55740c8134360c183c1 ] || { echo "usb_drivers.sh (met hook) md5 fout: $(md5sum $R/jci/scripts/usb_drivers.sh | cut -d' ' -f1)"; exit 1; }
[ "$(md5sum $R/jci/sm/sm.conf | cut -d' ' -f1)" = 74d9fc389b74fb01d0cfc2615a82c782 ] || { echo "sm.conf md5 fout"; exit 1; }

# ---- guard in /data_persist --------------------------------------------------------------------
mkdir -p $R/data_persist/oemplus
cp -r "$CMU" $R/data_persist/oemplus/guard
# GUARD.md5 moet in de chroot kloppen; in het harnas wordt guard-lib.sh nadien NIET Gewijzigd
# (sed's raken alleen modules/*/mod.sh), dus hier alleen het origineel checken.
( cd $R/data_persist/oemplus/guard && md5sum -c GUARD.md5 >/dev/null ) || { echo "GUARD.md5 klopt niet"; exit 1; }
# RONDE 2c: GUARD.md5 bevat alleen guard.sh+guard-lib.sh; de harnas-sed op modules raakt die niet.
# GENERIEKE TESTMODULES (besluit 2026-12-02: aa-module is geparkeerd in parked/; de bb119-suite
# gebruikt generieke modules): uitest (usbkey=ui, hooked) en aatest (usbkey=aa, hooked).
# Beiden zijn kopieen van de geparkeerde aa-module met een eigen naam; ze mounten dezelfde
# fake-doelen (/jci/usbmgr, /jci/aapa) zodat alle bestaande scenario's werken.
PARKED="$REPO/tests/fixtures/modules-aa"   # synthetic AA-module fixtures (no real binaries)
# cmu/modules bestaat in de repo niet (leeg na parkeren; git bewaart lege mappen niet)
mkdir -p "$R/data_persist/oemplus/guard/modules"
for m in uitest aatest; do
  uk=ui; [ "$m" = aatest ] && uk=aa
  cp -r "$PARKED" "$R/data_persist/oemplus/guard/modules/$m"
  for s in "$R/data_persist/oemplus/guard/modules/$m"/payload/*.stub; do mv "$s" "${s%.stub}.patched"; done
  sed -i -e "s/^name=NAMEPLACEHOLDER$/name=$m/" -e "s/^usbkey=.*/usbkey=$(echo $uk | tr a-z A-Z)/" "$R/data_persist/oemplus/guard/modules/$m/module.conf"
  # module.conf is nu gewzijigd -> MANIFEST.md5 opnieuw genereren zodat g_check_manifest groen is
  ( cd "$R/data_persist/oemplus/guard/modules/$m" && md5sum mod.sh aa-kit.sh module.conf payload/blmjciaapa.so.patched payload/svcjciusbmgr.so.patched > MANIFEST.md5 )
  # mod.sh logt met [${MODNAME:-aa-mod}]; in de tests valt de default terug op <naam>-mod
  sed -i "s/\${MODNAME:-aa-mod}/\${MODNAME:-$m-mod}/" "$R/data_persist/oemplus/guard/modules/$m/mod.sh"
  ( cd "$R/data_persist/oemplus/guard/modules/$m" && md5sum mod.sh aa-kit.sh module.conf payload/blmjciaapa.so.patched payload/svcjciusbmgr.so.patched > MANIFEST.md5 )
done
# state init (zoals guard-install.sh) - ALLE modules in de root (uitest/aatest/uiterm/uib2)
mkdir -p $R/data_persist/oemplus/guard/state $R/data_persist/oemplus/guard/log
S=$R/data_persist/oemplus/guard/state/guard.state
{ echo "mod.uitest.mode=off"; echo "mod.aatest.mode=off"; echo "mod.uiterm.mode=off"; echo "mod.uib2.mode=off"; echo "mod.splash.mode=off"; echo "mod.splashloop.mode=off"; echo "seq=0"; echo "end=8"; } > $S
# shim op zijn CMU-pad (gui-early, besluit 2026-12-02; aa-early.sh blijft kit 3.1)
mkdir -p $R/data_persist/dev/gui
cp "$CMU/shim/gui-early.sh" $R/data_persist/dev/gui/gui-early.sh
# echte kit 3.1 aa-early.sh + kit-MANIFEST voor de S2-harnastests (md5 = kit-MANIFEST check)
mkdir -p $R/kit
cp "$REPO/tests/fixtures/kit/aa-early.sh" $R/kit/aa-early.sh
cp "$REPO/tests/fixtures/kit/MANIFEST.md5" $R/data_persist/dev/aa/MANIFEST.md5
# oude kit bestanden (voor pariteit/DISABLE_AAPA)
echo "x" > $R/data_persist/dev/aa/DISABLE_AAPA

# backup van stock bestanden voor herstel na scenario's
cp $R/jci/sm/sm.conf $R/data_persist/oemplus/guard/.sm-stock.conf
mkdir -p $R/data_persist/oemplus/guard/.payload-stock
cp "$PARKED/payload/svcjciusbmgr.so.stub" $R/data_persist/oemplus/guard/.payload-stock/svcjciusbmgr.so.patched
# RONDE 2b: stock /jci/gui backup voor reset_env (uiterm/uib2 mounten over /jci/gui*)
cp -r $R/jci/gui $R/data_persist/oemplus/guard/.gui-stock
# SPLASH (2026-12-04): stock /jci/resources backup voor reset_env/reboot_keep (splash mount
# file-binds over /jci/resources/*.ivf; de mount-stub overschrijft het doelbestand)
cp -r $R/jci/resources $R/data_persist/oemplus/guard/.res-stock
# RONDE 2b: UI-modules in de testroot (kopie van cmu/modules, maar met harnas-paden):
# uiterm mount /jci/gui/apps/system/js/systemApp.js (stock placeholder md5 wijkt af van
# STOCK -> in het harnas patchen we de STOCK/PATCH md5's van de module naar de placeholders).
mkdir -p "$R/data_persist/oemplus/guard/modules"
cp -r "$CMU/modules/uiterm" "$R/data_persist/oemplus/guard/modules/uiterm"
# systemApp.js.patched is not shipped (stock file): build it from the stock dump if present,
# otherwise use a synthetic placeholder (the harness only needs a distinct md5).
UP="$R/data_persist/oemplus/guard/modules/uiterm/payload/systemApp.js.patched"
if [ ! -f "$UP" ]; then
  if [ -f "$REPO/stock/v74/jci/gui/apps/system/js/systemApp.js" ]; then
    patch -s -o "$UP" "$REPO/stock/v74/jci/gui/apps/system/js/systemApp.js" "$CMU/modules/uiterm/payload/systemApp-terminal.diff"
  else
    printf '/* synthetic uiterm payload placeholder (harness only) */\n' > "$UP"
  fi
fi
cp -r "$CMU/modules/uib2"   "$R/data_persist/oemplus/guard/modules/uib2"
# SPLASH (2026-12-04): splash-module in de testroot (echte payload = fabrieks-ivf's, dus de
# MANIFEST.md5 uit de repo klopt hier letterlijk; geen sed nodig - RES pad loopt via env)
cp -r "$CMU/modules/splash" "$R/data_persist/oemplus/guard/modules/splash"
( cd "$R/data_persist/oemplus/guard/modules/splash" && md5sum -c MANIFEST.md5 >/dev/null ) || { echo "splash MANIFEST.md5 klopt niet"; exit 1; }
# SPLASHLOOP (2026-12-04, Fable R1): splashloop-module in de testroot. MANIFEST.md5 klopt
# letterlijk (payload LoopK3.ivf echt). De paden lopen via env (RUN=/run, PROC=/fakeproc).
cp -r "$CMU/modules/splashloop" "$R/data_persist/oemplus/guard/modules/splashloop"
( cd "$R/data_persist/oemplus/guard/modules/splashloop" && md5sum -c MANIFEST.md5 >/dev/null ) || { echo "splashloop MANIFEST.md5 klopt niet"; exit 1; }
# SPLASHLOOP: splashplayer-stub op het CMU-pad /usr/bin/splashplayer - logt elke start naar
# /flags/splashplayer.calls, schrijft bij -p <pidfile> zijn eigen pid en "speelt" (slaapt)
# net als de echte speler (loop mode) tot hij kill -TERM krijgt.
mkdir -p "$R/usr/bin"
cat > "$R/usr/bin/splashplayer" <<'EOS'
#!/bin/sh
echo "splashplayer $*" >> /flags/splashplayer.calls
pidfile=; prev=
for a in "$@"; do
  [ "$prev" = "-p" ] && pidfile=$a
  prev=$a
done
[ -n "$pidfile" ] && echo $$ > "$pidfile"
while :; do sleep 1; done
EOS
chmod +x "$R/usr/bin/splashplayer"
: > "$R/flags/splashplayer.calls"
# harnas-paden: uiterm mount over /jci/gui/apps/system/js/systemApp.js (bestaat in mini-stock)
# uib2 mount over /jci/gui (bestaat). De payload-md5's in mod.sh zijn de echte CMU-md5's;
# in het harnas zijn de stock/patch bestanden placeholders -> patch uiterm mod.sh zodat
# STOCK = md5 van de placeholder en PATCH = md5 van de payload (die we wel echt hebben).
STOCK_MD5=$(md5sum $R/jci/gui/apps/system/js/systemApp.js | cut -d' ' -f1)
PATCH_MD5=$(md5sum "$R/data_persist/oemplus/guard/modules/uiterm/payload/systemApp.js.patched" | cut -d' ' -f1)
sed -i -e "s/^STOCK=.*/STOCK=$STOCK_MD5/" -e "s/^PATCH=.*/PATCH=$PATCH_MD5/" "$R/data_persist/oemplus/guard/modules/uiterm/mod.sh"
# uib2 (RONDE 2c): payload is nu payload/overlay; de VOLLEDIGE kopie staat in <mod>/gui en
# wordt in het harnas door arm gebouwd (g_build_uib2_tree uit mini-/jci/gui + overlay).
# PROOF/STOCK md5's in mod.sh patchen naar de harnas-placeholders:
#  - PROOF = overlay OemplusInject.js (echt bestand, md5 dynamisch; B2 v2.2 fixronde 2026-12-04: 542ba3fd...)
#  - PROOF2 = overlay MainMenuCtrl.js (T5, o@m: tweede bewijsbestand in mod.sh verify) - idem dynamisch
#  - STOCK = md5 van de mini index.html placeholder (v74-md5 0ad187b7... bestaat niet in harnas)
PROOF_MD5=$(md5sum "$R/data_persist/oemplus/guard/modules/uib2/payload/overlay/apps/ecoenergy/oemplus/OemplusInject.js" | cut -d' ' -f1)
PROOF2_MD5=$(md5sum "$R/data_persist/oemplus/guard/modules/uib2/payload/overlay/apps/system/controls/MainMenu/js/MainMenuCtrl.js" | cut -d' ' -f1)
STOCK_GUI_MD5=$(md5sum $R/jci/gui/index.html | cut -d' ' -f1)
sed -i -e "s/^PROOF_MD5=.*/PROOF_MD5=$PROOF_MD5/" -e "s/^PROOF2_MD5=.*/PROOF2_MD5=$PROOF2_MD5/" -e "s/^STOCK_MD5=.*/STOCK_MD5=$STOCK_GUI_MD5/" "$R/data_persist/oemplus/guard/modules/uib2/mod.sh"
# MANIFESTen regenereren na de sed (module.conf/mod.sh gewijzigd; payload = overlay nu)
( cd "$R/data_persist/oemplus/guard/modules/uiterm" && md5sum mod.sh module.conf payload/systemApp.js.patched > MANIFEST.md5 )
( cd "$R/data_persist/oemplus/guard/modules/uib2" && { md5sum mod.sh module.conf; find payload/overlay -type f | sort | xargs md5sum; } > MANIFEST.md5 )
# ---- /sbin stubs (mount/umount/sync/mv/cp/reboot) ----------------------------------------------
# mount-stub: logt naar /flags/mount.calls; bind = kopieer bron over doel + regel in /flags/mounts;
#              ro vfat = kopieer /stickfs/<devname>/ naar mountpoint. Faalinjectie via /flags/.
cat > $R/sbin/mount <<'EOS'
#!/bin/sh
echo "mount $*" >> /flags/mount.calls
args="$*"
case "$args" in
  *"-o bind "*|*"--bind"*)
    src=; dst=
    set -- $args
    while [ $# -gt 0 ]; do
      case "$1" in
        -o) shift; [ "$1" = bind ] && { shift; src=$1; shift; dst=$1; shift; continue; };;
        --bind) shift; src=$1; shift; dst=$1; shift; continue ;;
      esac
      shift
    done
    b=$(basename "$dst")
    [ -e /flags/fail_bind ] && exit 1
    [ -e "/flags/fail_bind.$b" ] && exit 1
    # RONDE 2b: bind van een DIRECTORY (uib2 mount de hele kopie over /jci/gui) kopieert de
    # hele boom (cp -r), net als een echte bind-mount de boom zichtbaar maakt. keep-backup
    # ook als directory, zodat umount de stock terug kan zetten.
    # LET OP: de mount-regel pas ERBIJ als de kopie gelukt is - bij cp-fout exit 1 ZONDER
    # regel in /flags/mounts (anders denkt verify dat de mount er staat terwijl hij faalde).
    if [ -d "$src" ]; then
      rm -rf "/flags/keep.$b"; mkdir -p "/flags/keep.$b"
      cp -r "$src/." "/flags/keep.$b/" 2>/dev/null
      rm -rf "$dst"; cp -r "$src" "$dst" 2>/dev/null || exit 1
    else
      cp "$src" "/flags/keep.$b" 2>/dev/null
      cp "$src" "$dst" 2>/dev/null || exit 1
    fi
    echo "/dev/root $dst relfs rw,relatime 0 0" >> /flags/mounts
    exit 0 ;;
  *"-o ro"*|*"-t vfat"*)
    # parse: -t vfat -o ro DEV MNT - splits op spaties zonder glob
    dev=; mnt=
    rest=$args
    while [ -n "$rest" ]; do
      a=${rest%% *}; [ "$rest" = "$a" ] && rest= || rest=${rest#* }
      case "$a" in
        -t|-o|vfat|ro) ;;
        /dev/*|/fakedev/*) dev=$a ;;
        *) [ -n "$a" ] && mnt=$a ;;
      esac
    done
    [ -e /flags/fail_romount ] && exit 1
    n=$(basename "$dev")
    [ -d "/stickfs/$n" ] || { echo "NOSTICKFS dev=[$dev] n=[$n]" >> /flags/probe.log; exit 1; }
    mkdir -p "$mnt" 2>/dev/null
    cp -r "/stickfs/$n/." "$mnt/" 2>/dev/null || exit 1
    echo "PROBE-MOUNT dev=[$dev] n=[$n] mnt=[$mnt] files=[$(ls "$mnt" 2>/dev/null | tr '\n' ',')]" >> /flags/probe.log
    echo "$dev $mnt vfat ro 0 0" >> /flags/mounts
    exit 0 ;;
  *remount*) [ -e /flags/fail_remount ] && exit 1; exit 0 ;;
esac
exit 0
EOS
cat > $R/sbin/umount <<'EOS'
#!/bin/sh
echo "umount $*" >> /flags/mount.calls
b=$(basename "$1")
if [ -f "/flags/keep.$b" ]; then
  [ -e /flags/fail_umount ] && exit 1
  [ -e "/flags/fail_umount.$b" ] && exit 1
  cp "/flags/keep.$b" "$1" 2>/dev/null; rm -f "/flags/keep.$b"
  grep -v " $1 " /flags/mounts > /flags/mounts.n 2>/dev/null; mv /flags/mounts.n /flags/mounts 2>/dev/null
elif [ -d "/flags/keep.$b" ]; then
  # RONDE 2b: directory-bind (uib2 over /jci/gui): stock boom terugzetten
  [ -e /flags/fail_umount ] && exit 1
  [ -e "/flags/fail_umount.$b" ] && exit 1
  rm -rf "$1"; cp -r "/flags/keep.$b" "$1" 2>/dev/null; rm -rf "/flags/keep.$b"
  grep -v " $1 " /flags/mounts > /flags/mounts.n 2>/dev/null; mv /flags/mounts.n /flags/mounts 2>/dev/null
else
  # ro-probe mount: alleen de mount-regel weg, inhoud van de kill-map mag blijven (echte umount ruimt op)
  grep -v " $1 " /flags/mounts > /flags/mounts.n 2>/dev/null; mv /flags/mounts.n /flags/mounts 2>/dev/null
  rm -rf "$1"/* "$1"/.[!.]* 2>/dev/null
fi
exit 0
EOS
cat > $R/sbin/sync <<'EOS'
#!/bin/sh
[ -e /flags/sync_hang ] && { sleep 30; exit 0; }
exit 0
EOS
for c in mv cp; do
cat > $R/sbin/$c <<EOS
#!/bin/sh
# faalinjectie: /flags/${c}_fail (substring van doelpad), /flags/${c}_noop, /flags/${c}_corrupt
last=
for a in "\$@"; do last=\$a; done
for fl in /flags/${c}_fail /flags/${c}_noop /flags/${c}_corrupt; do
  [ -s "\$fl" ] || continue
  pat=\$(cat "\$fl")
  case "\$last" in *"\$pat"*) ;; *) continue ;; esac
  case "\$(basename \$fl)" in
    ${c}_fail) exit 1 ;;
    ${c}_noop) exit 0 ;;
    ${c}_corrupt) /bin/busybox "\$@" 2>/dev/null; echo "#corrupt" >> "\$last" 2>/dev/null; rm -f "\$fl"; exit 0 ;;
  esac
done
exec /bin/busybox "$c" "\$@"
EOS
done
cat > $R/sbin/reboot <<'EOS'
#!/bin/sh
echo called >> /flags/reboot.calls
exit 0
EOS
chmod +x $R/sbin/*

# proces-teller init (tel-wrapper in /bin/busybox)
: > $R/flags/procs.count

# ---- /tests: inner test runner + scenario's ------------------------------------------------------
cp "$HERE/inner.sh" $R/tests/inner.sh
cp "$HERE/scenarios.sh" $R/tests/scenarios.sh 2>/dev/null || true
chmod +x $R/tests/* 2>/dev/null || true

# ---- fake proc/sys/dev init-bestanden -----------------------------------------------------------
: > $R/fakeproc/uptime; echo "12.50 3.00" > $R/fakeproc/uptime
: > $R/fakeproc/mounts
: > $R/fakeproc/partitions
printf 'MemFree: 100000 kB\nCached: 50000 kB\n' > $R/fakeproc/meminfo
# sysfs usb-storage: ALLEEN de interne lezer (2-1.1 -> sda). Telefoon/ASIX hebben geen
# usb-storage interface (zij zijn geen massaopslag), dus base = 1 interface.
mkdir -p "$R/fakesys/block/sda/2-1.1"
echo "Ultra Fast Media Reader" > "$R/fakesys/block/sda/2-1.1/product"
ln -sf "$R/fakesys/block/sda/2-1.1" "$R/fakesys/block/sda/device"
mkdir -p "$R/fakesys/usbstor/2-1.1:1.0" "$R/fakesys/usbstor/2-1.1"
echo "Ultra Fast Media Reader" > "$R/fakesys/usbstor/2-1.1/product"
ln -sf "$R/fakesys/block/sda/2-1.1" "$R/fakesys/usbstor/2-1.1:1.0/device"
echo "8 0 7761920 sda
8 1 7757824 sda1" > $R/fakeproc/partitions
# /dev nodes
: > $R/fakedev/sda; : > $R/fakedev/sda1

echo "root gebouwd: $R"
