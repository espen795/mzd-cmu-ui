#!/bin/sh
# stap0_v74.sh -- STD v1.3 Stap 0 / 5d tegen de v74-basislijn (amendement A1). Draait OP DE CMU (busybox 1.19 ash).
# Alleen LEZEN. Vervangt voor de B2/probe-sessie session_start.sh stap 0.2/0.3 en session_stop.sh 5d (v1.2 = v59-tabel).
# Gebruik: sh stap0_v74.sh [0|5d]     (alleen het label in de uitvoer verschilt)
# Exit: 0 = basislijn v74 OK, /jci/gui niet gemount | 1 = STOP (afwijking; niets doen, meld aan architect)
# Bron md5's: STD v1.2 tabel 2.1 rij 1-20 met v1.3-rijen 3/19/20 (A1), systemApp.js uit
# stock/v74/MD5SUMS.cmu (made on the CMU).
L=${1:-0}
RC=0
md5of() { md5sum "$1" 2>/dev/null | cut -d' ' -f1; }
bad() { echo "AFWIJKING $*"; RC=1; }

echo "=== Stap $L (v74-basislijn) uptime=$(cut -d' ' -f1 /proc/uptime) MemFree=$(grep MemFree /proc/meminfo | awk '{print $2}')kB opera-pid=$(ps | grep '[/]jci/opera/opera ' | awk '{print $1}' | tr '\n' ' ')"

# 1. Geen bind-mount op /jci/gui (beide weergaven; busybox toont de bind als "<dev> on /jci/gui type relfs", I1)
# A10 (v1.5.1): een FILE-bind-mount op /jci/gui/apps/system/js/systemApp.js (gui-early, pad + '/')
# matcht deze checks NIET (pad + spatie) -- dat is terecht: alleen een mount op /jci/gui zelf telt.
if grep -q " /jci/gui " /proc/mounts || mount | grep -q " on /jci/gui "; then
  bad "/jci/gui is gemount -- eerst umount /jci/gui + opera_reload_v13.sh"
else
  echo "OK   geen mount op /jci/gui"
  if grep -q " /jci/gui/apps/system/js/systemApp.js " /proc/mounts; then
    echo "OK   gui-early file-mount op systemApp.js gedetecteerd (A10)"
  fi
fi

# 2. /jci/gui = v74 (rij 1-3 = v74-handtekening; 4-15 coins/ellipse/glow; 16-20; plus systemApp.js)
while read -r M F; do
  H=$(md5of "/jci/gui/$F")
  [ "$H" = "$M" ] && echo "OK   /jci/gui/$F" || bad "/jci/gui/$F = ${H:-ontbreekt} (v74: $M)"
done <<'EOF'
0ad187b787e242953a9a7612f55bfcfb index.html
84071812f5641ca8c51ae366bd6da674 apps/system/controls/MainMenu/css/MainMenuCtrl.css
40ccb293b8c6f80960f0b953dd2e173e apps/system/controls/MainMenu/js/MainMenuCtrl.js
94eeb8a3e3e477741033fe147406d784 apps/system/controls/MainMenu/images/coins/HomeApps.png
429a724e0adac960163cf4959ac1ca25 apps/system/controls/MainMenu/images/coins/HomeApps_Focus.png
e4beac4d8f20ca928d1e66e95c7e1e1e apps/system/controls/MainMenu/images/coins/HomeAudio.png
e8090afd7926eb7c54271fab44da1f39 apps/system/controls/MainMenu/images/coins/HomeAudio_Focus.png
e9cbae25c339f15da1909a53ace33ce3 apps/system/controls/MainMenu/images/coins/HomeCom.png
7f1470c4ff389dc35a120109955f70a9 apps/system/controls/MainMenu/images/coins/HomeCom_Focus.png
2f4a0ed40ac17ada8342dfc70281d3a4 apps/system/controls/MainMenu/images/coins/HomeNav.png
eb1762d9ef5e62ed5bab839560491417 apps/system/controls/MainMenu/images/coins/HomeNav_Focus.png
f69c68c63d5745b67071ab87468f08ec apps/system/controls/MainMenu/images/coins/HomeSet.png
ef2ece1c2899a39f0550247103441f9f apps/system/controls/MainMenu/images/coins/HomeSet_Focus.png
7e843b9c2dac7fb86e53ea352100195b apps/system/controls/MainMenu/images/Ellipse.png
5c004face62306079b58a2dec3f64af7 apps/system/controls/MainMenu/images/highlights/Glow.png
65e757717209c62fa4f34ff2534cad30 common/css/common.css
e834943dc65dd691ed4f24d70df53bc9 common/images/background.png
54141e6009884cdd32b87343db4341f4 common/controls/List2/css/List2Ctrl.css
32e7ff1b6e0f32e469e31dc461fad76a common/controls/StatusBar/css/StatusBarCtrl.css
94607e35d394e4fd3095a6d600554b3c apps/system/templates/MainMenu/js/MainMenuTmplt.js
EOF
# A10 (v1.5.1, 2026-11-30): systemApp.js is UIT de lijst hierboven; stock v74 (383d...) OF de gui-early-patch
# (a9cd..., Terminal-item) zijn beide toegestaan -- de patch is een RAM-bind-mount, geen firmware-wijziging.
H=$(md5of "/jci/gui/apps/system/js/systemApp.js")
if [ "$H" = "383d7e688256e09b825ced9e3eb69ee9" ]; then echo "OK   /jci/gui/apps/system/js/systemApp.js (stock v74)"
elif [ "$H" = "a9cdde3ecde4647183d1e4d6575978a7" ]; then echo "OK   /jci/gui/apps/system/js/systemApp.js = gui-early patch (a9cd..., toegestaan A10)"
else bad "/jci/gui/apps/system/js/systemApp.js = ${H:-ontbreekt} (v74: 383d7e68..., gui-early: a9cdde3e...)"; fi

# 3. Nooit-wijzigen-bestanden (A1 stap 0.3)
while read -r M F; do
  H=$(md5of "$F")
  [ "$H" = "$M" ] && echo "OK   $F" || bad "$F = ${H:-ontbreekt} (basislijn: $M)"
done <<'EOF'
74d9fc389b74fb01d0cfc2615a82c782 /jci/sm/sm.conf
179342fb14e9761d5b32c0060085ec2c /data_persist/dev/bin/autorun
d41d8cd98f00b204e9800998ecf8427e /data/integration/cpugauge_off_flag
EOF
EXTRA=$(ls /data/integration 2>/dev/null | grep -v '^cpugauge_off_flag$')
[ -z "$EXTRA" ] && echo "OK   /data/integration bevat alleen cpugauge_off_flag" || bad "/data/integration bevat ook: $(echo $EXTRA)"

# 4. Info (geen STOP): AA-patch tmpfs-mounts (verwacht aanwezig, AA-hub-project) en vrije ruimte
echo "INFO AA-tmpfs-mounts: $(grep -c -e svcjciusbmgr -e blmjciaapa /proc/mounts) (verwacht 2)"
echo "INFO $(df /data_persist | tail -1)"

if [ "$RC" = 0 ]; then echo "STAP $L OK: v74-basislijn, niet gemount"; else echo "STAP $L STOP: afwijking hierboven -- niets wijzigen, meld aan architect (of the owner wijst nieuwe nulmeting aan, A1)"; fi
exit $RC
