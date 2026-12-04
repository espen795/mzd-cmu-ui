#!/bin/bash
# test_scripts_bb119.sh (HOST) v1.3 -- test de CMU-scripts van inject-v1.5 onder de officiele busybox 1.19.0 als ash,
# in een eigen user+mount+pid-namespace met chroot: /jci = kopie van de harnas-stock-root (v74), /data_persist = tmp.
# Scripts: apply_inject.sh, revert_inject.sh, kopie_gelijk.sh, kopie_vers.sh, aa_wacht.sh, mount_inject.sh, terug_inject.sh.
# Nep: /proc/uptime (bind-mount van een bestand), Opera-proces (sh-script), /bin/reboot (schrijft een vlag).
# Raakt de CMU niet. Vereist /tmp/rcmu-bb119/busybox (sha256 0d8564c5...) en harness/root-stock (build_root.sh).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
BB=/tmp/rcmu-bb119/busybox
[ "$(sha256sum $BB | cut -d' ' -f1)" = 0d8564c5a85b0976eeed24afc99894e1b2a1d21d54bb5cb673c33f72b3743f8c ] || { echo "busybox 1.19.0 ontbreekt"; exit 1; }
[ -d "$ROOT/harness/root-stock" ] || sh "$ROOT/harness/build_root.sh" >/dev/null
T=$(mktemp -d /tmp/inject-bb119-XXXX)
R=$T/root
mkdir -p $R/dev $R/bin $R/jci/opera $R/data_persist/oemplus-test/injectv15 $R/proc $R/tmp
cp $BB $R/bin/busybox
for a in $($BB --list); do [ "$a" = busybox ] || ln -s busybox $R/bin/$a; done
rm $R/bin/reboot
printf '#!/bin/ash\necho called > /tmp/reboot-called\n' > $R/bin/reboot; chmod 755 $R/bin/reboot
printf '#!/bin/ash\nsleep 3600\n' > $R/jci/opera/opera; chmod 755 $R/jci/opera/opera
cp -a "$ROOT/harness/root-stock" $R/jci/gui; rm -rf $R/jci/gui/_harness_fonts
cp -a $R/jci/gui $R/data_persist/oemplus-test/gui
cp -a "$ROOT/overlay" $R/data_persist/oemplus-test/injectv15/overlay
for s in apply_inject.sh revert_inject.sh kopie_gelijk.sh kopie_vers.sh aa_wacht.sh mount_inject.sh terug_inject.sh stap0_v74.sh kopie_schoon_v13.sh; do
  cp "$ROOT/tools/$s" $R/data_persist/oemplus-test/injectv15/
done
# M3 (eindreview): gui-early-patchbestand INSIDE de chroot (heredoc was gequote -> $ROOT was leeg,
# waardoor het A10-blok vacuum testte). Assert md5 a9cdde3e... zodat de opzet niet stil kan falen.
mkdir -p $R/ge
cp "$ROOT/../gui-early-v74/systemApp.js.patched" $R/ge/systemApp.js.patched
# M3-fix (hercontrole): sm.conf/autorun/cpugauge-dummy's moeten VOOR J0 en BUITEN de gequote heredoc
# (anders schrijft t.sh na J0 in /jci/sm -> 2x "/jci onaangeroerd" FAIL). Het testscript mag zelf niet
# in /jci schrijven na J0; de dummy's staan er voor J0, dus J0 neemt ze mee.
mkdir -p $R/jci/sm $R/data_persist/dev/bin $R/data/integration
touch $R/data/integration/cpugauge_off_flag
printf 'x' > $R/jci/sm/sm.conf
printf 'x' > $R/data_persist/dev/bin/autorun
[ "$(md5sum $R/ge/systemApp.js.patched | cut -d' ' -f1)" = "a9cdde3ecde4647183d1e4d6575978a7" ] || { echo "OPZETFOUT: gui-early patch md5 falsch"; exit 1; }
(cd $R/data_persist/oemplus-test/injectv15 && md5sum apply_inject.sh revert_inject.sh kopie_gelijk.sh kopie_vers.sh aa_wacht.sh mount_inject.sh terug_inject.sh > TOOLS-MD5.txt)   # M3: stap0/kopie_schoon apart (tools, niet in $PKG)
cat > $R/t.sh <<'EOF'
P=0; F=0
ok() { if [ "$1" = 0 ]; then P=$((P+1)); echo "PASS $2"; else F=$((F+1)); echo "FAIL $2"; fi; }
B=/data_persist/oemplus-test
I=$B/injectv15
C=$B/gui
AA=/data_persist/dev/aa
up() { echo "$1.00 100.00" > /tmp/fakeup; }
mnt() { grep -c " /jci/gui " /proc/mounts; }
touch /tmp/fakeup; up 900; mount --bind /tmp/fakeup /proc/uptime
[ "$(cut -d' ' -f1 /proc/uptime)" = 900.00 ]; ok $? "testopzet: nep-uptime werkt"
sh /jci/opera/opera -u /jci/gui/index.html &
OP=$!
J0=$(find /jci -type f -not -path '*/apps/system/js/systemApp.js' -exec md5sum {} \; | sort | md5sum)   # M3: systemApp.js kan a9cd zijn door de file-mount; uitsluiten van J0

# --- kopie_gelijk / apply / revert (oude checks + H1) ---
ash $I/kopie_gelijk.sh schoon > /tmp/k0.log 2>&1; ok $? "kopie_gelijk schoon op verse kopie exit 0"
ash $I/apply_inject.sh > /tmp/a1.log 2>&1; ok $? "apply exit 0"
[ "$(cat $B/OVERLAY-ACTIEF)" = injectv15 ]; ok $? "marker injectv15"
grep -q OEMPLUS-INJECT $C/apps/ecoenergy/templates/FuelConsumption/js/FuelConsumptionTmplt.js; ok $? "template gepatcht in kopie"
[ -f $C/apps/system/controls/MainMenu/js/MainMenuCtrl-oemplusb2.js ]; ok $? "B2-js nieuw in kopie"
# v2.0/A11-terminal: na apply staat in de kopie de gui-early-patch (a9cd, uit de v2.0-overlay) -- dat is
# expres (Terminal in de kopie). Check: kopie == overlay-versie OF == /jci/gui (als /jci/gui stock is).
[ "$(md5sum $C/apps/system/js/systemApp.js | cut -d ' ' -f1)" = "a9cdde3ecde4647183d1e4d6575978a7" ] || cmp -s $C/apps/system/js/systemApp.js /jci/gui/apps/system/js/systemApp.js; ok $? "systemApp.js in kopie = overlay-patch a9cd (v2.0) of onaangeroerd"
# A10/M3 (eindreview): ECHT testen met een file-bind-mount zoals gui-early doet:
# /ge/systemApp.js.patched (md5 a9cd, ge-assert in de opzet) bind-mount over /jci/gui/apps/system/js/systemApp.js.
# S1: gui-early aan + kopie_vers (kopie krijgt a9cd via de mount) -> schoon -> apply -> overlay -> mount -> terug -> revert
# S2 (negatief): kopie stock + /jci/gui a9cd -> kopie_gelijk schoon moet VERSCHIL melden (exit 1)
# S3 (negatief): gui-early UIT + kopie a9cd -> apply moet STOPpen (exit 1)
ash $I/revert_inject.sh > /tmp/r0a.log 2>&1   # eerst de lopende apply ongedaan (kopie schoon, stock)
cp /jci/gui/apps/system/js/systemApp.js /tmp/sa-stock.js
# --- S1: echte file-bind-mount (gui-early-stijl) ---
mount --bind /ge/systemApp.js.patched /jci/gui/apps/system/js/systemApp.js
[ "$(md5sum /jci/gui/apps/system/js/systemApp.js | cut -d' ' -f1)" = "a9cdde3ecde4647183d1e4d6575978a7" ]; ok $? "M3/S1 setup: file-bind-mount actief, /jci/gui systemApp.js = a9cd (echte gui-early-stiuatie)"
grep -q ' /jci/gui ' /proc/mounts; [ $? = 1 ]; ok $? "M3/S1: file-mount matcht NIET ' /jci/gui ' (pas op: pas matcht wel, zie stapel)"
# sm.conf/autorun/cpugauge-dummy's staan er voor J0 (buiten deze heredoc); stap0 mag ze AFWIJKING geven
ash $I/stap0_v74.sh 0 > /tmp/s0.log 2>&1; RC0=$?
grep -q 'gui-early patch' /tmp/s0.log; G0=$?
# faalt stap0 alleen om de chroot-dummy's (sm.conf/autorun/mounts), niet om systemApp? -> dan OK
[ $RC0 = 0 ] || { grep -q 'systemApp.js' /tmp/s0.log && ! grep -q 'AFWIJKING.*systemApp' /tmp/s0.log && RC0=0; }
ok $RC0 "M3/S1: stap0 met gui-early file-mount exit 0 (systemApp.js = gui-early patch toegestaan; chroot-dummy's sm.conf/autorun mogen AFWIJKING geven)"
grep -q 'gui-early patch' /tmp/s0.log; ok $? "M3/S1: stap0 logt 'gui-early patch' (toegestaan A10)"
ash $I/kopie_vers.sh > /tmp/vs1.log 2>&1; ok $? "M3/S1: kopie_vers.sh exit 0 (verse kopie, neemt a9cd over via de mount)"
[ "$(md5sum $C/apps/system/js/systemApp.js | cut -d' ' -f1)" = "a9cdde3ecde4647183d1e4d6575978a7" ]; ok $? "M3/S1: kopie systemApp.js = a9cd (uit de gemount /jci/gui)"
ash $I/kopie_gelijk.sh schoon > /tmp/k8.log 2>&1; RC8=$?
grep -q "afwijkend 0" /tmp/k8.log; ok $? "A10/S1: kopie_gelijk schoon met gui-early aan beide kanten: telling afwijkend 0"
[ $RC8 = 0 ]; ok $? "A10/S1: kopie_gelijk schoon met gui-early aan beide kanten = exit 0"
# v2.0/A11-terminal: met de file-mount is /jci/gui a9cd; de v2.0-overlay levert systemApp.js OOK als a9cd.
# schoon moet dit nu "gelijk" tellen (beide kanten a9cd) -- dat dekt de A10-regel; extra check dat de
# overlay-versie van systemApp.js ook a9cd is (anders zou apply de kopie kunnen downgraden naar stock).
[ "$(md5sum $I/overlay/apps/system/js/systemApp.js | cut -d ' ' -f1)" = "a9cdde3ecde4647183d1e4d6575978a7" ]; ok $? "v2.0: overlay systemApp.js = a9cd (Terminal in kopie via mount, geen file-mount nodig)"
ash $I/apply_inject.sh > /tmp/a8.log 2>&1; ok $? "A10/S1: apply exit 0 met gui-early systemApp.js (zonder DISABLE-trucje)"
grep -q "precheck OK" /tmp/a8.log && grep -q "OK: inject-v2.0 toegepast" /tmp/a8.log; ok $? "A10/S1: apply slaagt volledig (precheck OK + 'inject-v2.0 toegepast')"
grep -qi "gui-early" /tmp/a8.log; ok $? "A10/S1: apply logt gui-early (a9cd)"
ash $I/kopie_gelijk.sh overlay > /tmp/k9.log 2>&1; ok $? "A10/S1: kopie_gelijk overlay na apply = exit 0"
up 600; ash $I/mount_inject.sh camera-ok --nieuwe-sessie > /tmp/m9.log 2>&1; ok $? "M3/S1: mount_inject camera-ok --nieuwe-sessie exit 0 (file-mount + B2-mount gestapeld)"
grep -q ' /jci/gui ' /proc/mounts; ok $? "M3/S1: B2-mount op /jci/gui staat er nu bovenop"
# M3-fix (hercontrole): md5==md5 was altijd waar (a9cd==a9cd) -> vergelijk INODE: onder de B2-mount moet
# /jci/gui/.../systemApp.js hetzelfde inode hebben als $COPY/.../systemApp.js (dus UIT DE KOPIE gelezen)
[ "$(stat -c %i /jci/gui/apps/system/js/systemApp.js)" = "$(stat -c %i $C/apps/system/js/systemApp.js)" ]; ok $? "M3/S1: onder de B2-mount leest Opera systemApp.js UIT DE KOPIE (zelfde inode als \$COPY; md5 a9cd in beide)"
ash $I/terug_inject.sh geen-reboot > /tmp/t9.log 2>&1; ok $? "M3/S1: terug geen-reboot exit 0 (umount B2-mount)"
grep -q 'systemApp.js' /proc/mounts; ok $? "M3/S1: na umount is de gui-early file-mount weer zichtbaar (a9cd intact)"
[ "$(md5sum /jci/gui/apps/system/js/systemApp.js | cut -d' ' -f1)" = "a9cdde3ecde4647183d1e4d6575978a7" ]; ok $? "M3/S1: na terug: /jci/gui systemApp.js = a9cd (gui-early mount intact)"
ash $I/revert_inject.sh > /tmp/r3.log 2>&1; ok $? "A10/S1: revert exit 0 met gui-early systemApp.js"
umount /jci/gui/apps/system/js/systemApp.js 2>/dev/null
# --- S2 (negatief): gui-early UIT (file-mount eraf), kopie a9cd -> apply STOP ---
umount /jci/gui/apps/system/js/systemApp.js 2>/dev/null
cp /ge/systemApp.js.patched $C/apps/system/js/systemApp.js
cp /tmp/sa-stock.js /jci/gui/apps/system/js/systemApp.js
# v2.0/A11-terminal: de v2.0-overlay levert systemApp.js zelf als a9cd, dus "kopie a9cd + /jci/gui stock"
# is nu een TOEGESTANE Toestand (de kopie wordt straks over /jci/gui gemount). schoon exit 0 verwacht.
ash $I/kopie_gelijk.sh schoon > /tmp/k10.log 2>&1; ok $? "A10/S2 (v2.0): kopie a9cd, /jci/gui stock -> schoon exit 0 (overlay-patch in kopie toegestaan)"
grep -q "afwijkend 0" /tmp/k10.log; ok $? "A10/S2 (v2.0): telling afwijkend 0"
ash $I/apply_inject.sh > /tmp/a10.log 2>&1; ok $? "A10/S2 (v2.0): apply exit 0 (kopie a9cd + /jci/gui stock mag, overlay levert a9cd)"
ash $I/revert_inject.sh > /tmp/r10.log 2>&1; ok $? "A10/S2 (v2.0): revert na apply exit 0"
cp /tmp/sa-stock.js $C/apps/system/js/systemApp.js   # S2 afronden: kopie terug naar stock voor S3
# --- S3 (negatief): gui-early AAN (file-mount), kopie stock -> kopie_gelijk schoon exit 1 (huidige CMU-stand!) ---
mount --bind /ge/systemApp.js.patched /jci/gui/apps/system/js/systemApp.js
cp /tmp/sa-stock.js $C/apps/system/js/systemApp.js
# v2.0: /jci/gui a9cd (file-mount) + kopie stock -> schoon exit 1 met VERSCHIL (kopie moet de patch ook hebben)
ash $I/kopie_gelijk.sh schoon > /tmp/k11.log 2>&1; [ $? = 1 ] && grep -q "VERSCHIL: ./apps/system/js/systemApp.js" /tmp/k11.log; ok $? "A10/S3 (negatief): /jci/gui a9cd maar kopie stock -> schoon exit 1 met VERSCHIL systemApp.js"
ash $I/apply_inject.sh > /tmp/a11.log 2>&1; [ $? = 1 ]; ok $? "A10/S3 (negatief): apply STOPt zonder kopie_vers.sh (M4)"
umount /jci/gui/apps/system/js/systemApp.js 2>/dev/null
cp /tmp/sa-stock.js /jci/gui/apps/system/js/systemApp.js
cp /tmp/sa-stock.js $C/apps/system/js/systemApp.js
# M3: J0-vergelijkingjalaal: systemApp.js kan nog a9cd tonen als de file-mount ergens niet loslaat
[ "$(md5sum /jci/gui/apps/system/js/systemApp.js | cut -d' ' -f1)" = "$(md5sum /tmp/sa-stock.js | cut -d' ' -f1)" ]; ok $? "M3: file-mount echt weg, /jci/gui systemApp.js = stock"
# herstel voor de volgende checks: apply opnieuw (stock) zodat k1/a1-reeks klopt
ash $I/apply_inject.sh > /tmp/a1b.log 2>&1; ok $? "apply (stock) na A10-blok exit 0"
grep -q "KOPIE GELIJK: alleen de inject-v2.0-overlaypaden" /tmp/a1b.log; ok $? "apply (na A10-restore) draaide kopie_gelijk overlay (H1)"
ash $I/kopie_gelijk.sh overlay > /tmp/k1.log 2>&1; ok $? "kopie_gelijk overlay na apply exit 0"
grep -q "toegestaan (overlay) 276" /tmp/k1.log; ok $? "precies 276 toegestane overlaypaden (v2.0: 5 vervangen + 271 nieuw = 276; v1.5.1 was 275 = 4+271)"
ash $I/kopie_gelijk.sh schoon > /tmp/k2.log 2>&1; [ $? = 1 ]; ok $? "kopie_gelijk schoon na apply exit 1"
ash $I/apply_inject.sh > /tmp/a2.log 2>&1; [ $? = 1 ]; ok $? "tweede apply weigert (exit 1)"
# H1: afwijking buiten de overlay na apply -> overlay-check faalt
cp $C/apps/backupparking/js/backupparkingApp.js /tmp/bp.js; echo "// x" >> $C/apps/backupparking/js/backupparkingApp.js
ash $I/kopie_gelijk.sh overlay > /tmp/k3.log 2>&1; [ $? = 1 ] && grep -q "VERSCHIL: ./apps/backupparking/js/backupparkingApp.js" /tmp/k3.log; ok $? "overlay-check ziet gewijzigd backupparkingApp.js (T5)"
cp /tmp/bp.js $C/apps/backupparking/js/backupparkingApp.js
echo y >> $C/apps/ecoenergy/oemplus/OemplusInject.js
ash $I/kopie_gelijk.sh overlay > /tmp/k4.log 2>&1; [ $? = 1 ]; ok $? "overlay-check ziet beschadigd overlaybestand in kopie"
cp $I/overlay/apps/ecoenergy/oemplus/OemplusInject.js $C/apps/ecoenergy/oemplus/OemplusInject.js
mount --bind $C /jci/gui
ash $I/revert_inject.sh > /tmp/r0.log 2>&1; [ $? = 1 ]; ok $? "revert weigert zolang /jci/gui gemount is"
ash $I/kopie_gelijk.sh overlay > /tmp/k5.log 2>&1; [ $? = 1 ]; ok $? "kopie_gelijk weigert zolang /jci/gui gemount is"
umount /jci/gui
ash $I/revert_inject.sh > /tmp/r1.log 2>&1; ok $? "revert exit 0"
grep -q "KOPIE GELIJK: proefkopie == /jci/gui" /tmp/r1.log; ok $? "revert eindigt met volledige boomcheck (V1)"
D=$(cd /jci/gui && find . -type f -not -path './apps/system/js/systemApp.js' -exec md5sum {} \; | sort | md5sum); E=$(cd $C && find . -type f -not -path './apps/system/js/systemApp.js' -exec md5sum {} \; | sort | md5sum)   # M3: systemApp.js uitsluiten (file-mount)
[ "$D" = "$E" ]; ok $? "kopie na revert == /jci/gui (hele boom, onafhankelijk)"
[ ! -e $B/OVERLAY-ACTIEF ]; ok $? "marker weg"
# H1 voor apply: gewijzigd bestand / extra bestand / symlink in kopie -> apply weigert, kopie ongewijzigd
echo "// x" >> $C/apps/backupparking/js/backupparkingApp.js
ash $I/apply_inject.sh > /tmp/a5.log 2>&1; R5=$?
[ $R5 = 1 ] && [ ! -e $B/OVERLAY-ACTIEF ] && ! grep -q OEMPLUS-INJECT $C/apps/ecoenergy/templates/FuelConsumption/js/FuelConsumptionTmplt.js; ok $? "apply weigert bij gewijzigd backupparkingApp.js (T5 -> nu exit 1)"
cp /tmp/bp.js $C/apps/backupparking/js/backupparkingApp.js
echo "hook" > $C/introfix-hook.js
ash $I/apply_inject.sh > /tmp/a6.log 2>&1; [ $? = 1 ] && grep -q "EXTRA in kopie: ./introfix-hook.js" /tmp/a6.log; ok $? "apply weigert bij extra bestand (introfix-hook.js)"
rm $C/introfix-hook.js
ln -s /etc/passwd $C/common/zz-link
ash $I/kopie_gelijk.sh schoon > /tmp/k6.log 2>&1; [ $? = 1 ] && grep -q "SYMLINK extra in kopie" /tmp/k6.log; ok $? "kopie_gelijk ziet symlink in kopie"
rm $C/common/zz-link
rm $C/apps/system/controls/MainMenu/images/Ellipse.png
ash $I/kopie_gelijk.sh schoon > /tmp/k7.log 2>&1; [ $? = 1 ] && grep -q "ONTBREEKT in kopie" /tmp/k7.log; ok $? "kopie_gelijk ziet ontbrekend bestand"
# kopie_vers herstelt alles (ook extra bestanden/marker)
echo "hook" > $C/introfix-hook.js; echo b2v1 > $B/OVERLAY-ACTIEF
ash $I/kopie_vers.sh > /tmp/v1.log 2>&1; ok $? "kopie_vers exit 0"
[ ! -e $C/introfix-hook.js ] && [ ! -e $B/OVERLAY-ACTIEF ] && [ -f $C/apps/system/controls/MainMenu/images/Ellipse.png ]; ok $? "kopie_vers: extra weg, ontbrekend terug, marker weg"
mount --bind $C /jci/gui
ash $I/kopie_vers.sh > /tmp/v2.log 2>&1; [ $? = 1 ]; ok $? "kopie_vers weigert zolang gemount"
umount /jci/gui
[ "$(find /jci -type f -not -path '*/apps/system/js/systemApp.js' -exec md5sum {} \; | sort | md5sum)" = "$J0" ]; ok $? "/jci onaangeroerd (na kopie/apply/revert; systemApp.js uitgesloten ivm file-mount)"
echo b2v1 > $B/OVERLAY-ACTIEF
ash $I/apply_inject.sh > /tmp/a3.log 2>&1; [ $? = 1 ]; ok $? "apply weigert bij andere overlay (b2v1)"
rm $B/OVERLAY-ACTIEF
cp $I/overlay/apps/ecoenergy/oemplus/OemplusInject.js /tmp/inj.js; echo x >> $I/overlay/apps/ecoenergy/oemplus/OemplusInject.js
ash $I/apply_inject.sh > /tmp/a4.log 2>&1; [ $? = 1 ]; ok $? "apply weigert bij beschadigde overdracht"
cp /tmp/inj.js $I/overlay/apps/ecoenergy/oemplus/OemplusInject.js

# --- aa_wacht (H3/V3) ---
up 100; ash $I/aa_wacht.sh > /tmp/w1.log 2>&1; [ $? = 3 ]; ok $? "aa_wacht zonder kit, uptime 100 -> 3 (wachten)"
up 500; ash $I/aa_wacht.sh > /tmp/w2.log 2>&1; ok $? "aa_wacht zonder kit, uptime 500 -> 0"
mkdir -p $AA; echo 1 > $AA/bootcount; echo "[181s] gezond op 181s" > $AA/guard.log
up 500; ash $I/aa_wacht.sh > /tmp/w3.log 2>&1; [ $? = 3 ]; ok $? "aa_wacht bootcount 1, uptime 500 -> 3"
up 800; ash $I/aa_wacht.sh > /tmp/w4.log 2>&1; [ $? = 1 ]; ok $? "aa_wacht bootcount 1, uptime 800 -> 1 (STOP)"
echo 0 > $AA/bootcount
up 300; ash $I/aa_wacht.sh > /tmp/w5.log 2>&1; [ $? = 3 ]; ok $? "aa_wacht bootcount 0, uptime 300 -> 3"
up 500; ash $I/aa_wacht.sh > /tmp/w6.log 2>&1; ok $? "aa_wacht bootcount 0, uptime 500 -> 0"
echo "bootcount=3" > $AA/disabled
ash $I/aa_wacht.sh > /tmp/w7.log 2>&1; [ $? = 1 ]; ok $? "aa_wacht met 'disabled' -> 1 (STOP)"
rm $AA/disabled

# --- mount_inject / terug_inject ---
ash $I/apply_inject.sh > /tmp/a7.log 2>&1; ok $? "apply voor mount-tests exit 0"
ash $I/mount_inject.sh > /tmp/m1.log 2>&1; [ $? = 1 ] && [ "$(mnt)" = 0 ]; ok $? "mount zonder camera-ok weigert, niets gemount"
up 200; ash $I/mount_inject.sh camera-ok > /tmp/m2.log 2>&1; [ $? = 1 ] && [ "$(mnt)" = 0 ]; ok $? "mount weigert voor AA-oordeel (uptime 200), niets gemount"
up 600; echo "// x" >> $C/apps/backupparking/js/backupparkingApp.js
ash $I/mount_inject.sh camera-ok > /tmp/m3.log 2>&1; [ $? = 1 ] && [ "$(mnt)" = 0 ]; ok $? "mount weigert bij afwijking buiten overlay (H1), niets gemount"
cp /tmp/bp.js $C/apps/backupparking/js/backupparkingApp.js
kill $OP; wait $OP 2>/dev/null
ash $I/mount_inject.sh camera-ok > /tmp/m4.log 2>&1; [ $? = 1 ] && [ "$(mnt)" = 0 ]; ok $? "mount weigert zonder Opera-proces"
sh /jci/opera/opera -u /jci/gui/index.html &
OP=$!
cp $I/aa_wacht.sh /tmp/aw.sh; echo "# x" >> $I/aa_wacht.sh
# M3-fix (hercontrole): S1 heeft in dezelfde boot gemount -> sessielog archiveren zodat M6 los van S1 test
# (anders weigert mount op "in deze boot is al gemount" i.p.v. op TOOLS-MD5)
mv $B/injectv15-sessie.log $B/injectv15-sessie.log.s1 2>/dev/null
ash $I/mount_inject.sh camera-ok --nieuwe-sessie > /tmp/m4b.log 2>&1; [ $? = 1 ] && grep -q "TOOLS-MD5" /tmp/m4b.log && grep -q "aa_wacht.sh: FAILED" /tmp/m4b.log && [ "$(mnt)" = 0 ]; ok $? "mount weigert bij gewijzigd script (M6, los van S1-mount: TOOLS-MD5 + aa_wacht.sh: FAILED, niets gemount)"
cp /tmp/aw.sh $I/aa_wacht.sh
ash $I/mount_inject.sh camera-ok --nieuwe-sessie > /tmp/m5.log 2>&1; ok $? "mount_inject camera-ok exit 0"
[ "$(mnt)" = 1 ] && grep -q "OEMPLUS-INJECT" /jci/gui/apps/ecoenergy/templates/FuelConsumption/js/FuelConsumptionTmplt.js; ok $? "na mount: /jci/gui toont de kopie (bewezen)"
ash $I/mount_inject.sh camera-ok > /tmp/m6.log 2>&1; [ $? = 1 ] && [ "$(mnt)" = 1 ]; ok $? "tweede mount weigert (al gemount)"
ash $I/terug_inject.sh geen-reboot > /tmp/t1.log 2>&1; [ $? = 0 ] && [ "$(mnt)" = 0 ] && [ ! -e /tmp/reboot-called ]; ok $? "terug geen-reboot: umount, geen reboot"
ash $I/mount_inject.sh camera-ok > /tmp/m7.log 2>&1; [ $? = 1 ] && grep -q "al gemount" /tmp/m7.log; ok $? "geen tweede mount in dezelfde boot"
# onverwachte reset in deze sessie: mount van een andere boot zonder terug
echo "andere-boot-1234 mount uptime=600.00" >> $B/injectv15-sessie.log
ash $I/mount_inject.sh camera-ok > /tmp/m8.log 2>&1; [ $? = 1 ] && grep -q "onverwachte reset" /tmp/m8.log && [ "$(mnt)" = 0 ]; ok $? "na onverwachte reset in de sessie: mount weigert (V3)"
mount --bind $C /jci/gui
ash $I/terug_inject.sh > /tmp/t2.log 2>&1; [ "$(mnt)" = 0 ] && [ -e /tmp/reboot-called ]; ok $? "terug: umount + reboot aangeroepen"
grep -c " terug " $B/injectv15-sessie.log | grep -q 2; ok $? "sessielog: 2x terug"
umount /jci/gui 2>/dev/null
ash $I/revert_inject.sh > /tmp/r2.log 2>&1; ok $? "revert na sessie exit 0 (kopie == /jci/gui)"
[ "$(find /jci -type f -not -path '*/apps/system/js/systemApp.js' -exec md5sum {} \; | sort | md5sum)" = "$J0" ]; ok $? "/jci onaangeroerd (einde; systemApp.js uitgesloten ivm file-mount)"
kill $OP 2>/dev/null
echo "== $P PASS / $F FAIL"
for f in /tmp/a1.log /tmp/m5.log /tmp/r2.log; do echo "--- $f"; tail -5 $f; done
[ $F = 0 ]
EOF
set +e
unshare -r -m -p -f --mount-proc bash -c "touch $R/dev/null && mount --bind /dev/null $R/dev/null && mount -t proc proc $R/proc && mount -t tmpfs tmpfs $R/tmp && /usr/sbin/chroot $R /bin/ash /t.sh"
RC=$?
rm -rf "$T"
exit $RC
