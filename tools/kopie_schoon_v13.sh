#!/bin/sh
# kopie_schoon_v13.sh -- zet de 12 grafiet-PNG's van W7 in de PROEFKOPIE terug naar het v74-origineel (R-cmu M3/V3).
# Draait OP DE CMU (busybox 1.19 ash). Bron = /jci/gui (alleen lezen, mag NIET gemount zijn).
# Schrijft uitsluitend onder /data_persist/oemplus-test/gui/apps/system/controls/MainMenu/images/.
# Idempotent: bestanden die al origineel zijn worden niet aangeraakt.
# Daarna: volledige controle van apps/system/controls/MainMenu/ (kopie == /jci/gui, behalve images/b2/ van B2).
# Exit: 0 = kopie schoon (12x OK + map gelijk) | 1 = precheck faalt (niets gewijzigd) | 2 = fout tijdens/na kopiëren
BASE=/data_persist/oemplus-test
COPY=$BASE/gui
I=apps/system/controls/MainMenu/images
MM=apps/system/controls/MainMenu

fail() { echo "STOP: $*"; exit 1; }
md5of() { md5sum "$1" 2>/dev/null | cut -d' ' -f1; }

[ -d "$COPY" ] || fail "proefkopie $COPY ontbreekt (eerst STD stap A: cp -a /jci/gui $COPY)"
[ -L "$COPY" ] && fail "$COPY is een symlink"
if grep -q " /jci/gui " /proc/mounts || mount | grep -q " on /jci/gui "; then fail "/jci/gui is gemount -- eerst umount /jci/gui + opera_reload_v13.sh"; fi
[ -e "$BASE/OVERLAY-ACTIEF" ] && fail "overlay '$(cat "$BASE/OVERLAY-ACTIEF")' staat nog in de kopie (OVERLAY-ACTIEF) -- eerst revert"
for D in "$COPY/apps" "$COPY/apps/system" "$COPY/apps/system/controls" "$COPY/$MM" "$COPY/$I" "$COPY/$I/coins" "$COPY/$I/highlights"; do
  [ -L "$D" ] && fail "map $D is een symlink"
  [ -d "$D" ] || fail "map $D ontbreekt"
done

LIST='94eeb8a3e3e477741033fe147406d784 coins/HomeApps.png
429a724e0adac960163cf4959ac1ca25 coins/HomeApps_Focus.png
e4beac4d8f20ca928d1e66e95c7e1e1e coins/HomeAudio.png
e8090afd7926eb7c54271fab44da1f39 coins/HomeAudio_Focus.png
e9cbae25c339f15da1909a53ace33ce3 coins/HomeCom.png
7f1470c4ff389dc35a120109955f70a9 coins/HomeCom_Focus.png
2f4a0ed40ac17ada8342dfc70281d3a4 coins/HomeNav.png
eb1762d9ef5e62ed5bab839560491417 coins/HomeNav_Focus.png
f69c68c63d5745b67071ab87468f08ec coins/HomeSet.png
ef2ece1c2899a39f0550247103441f9f coins/HomeSet_Focus.png
7e843b9c2dac7fb86e53ea352100195b Ellipse.png
5c004face62306079b58a2dec3f64af7 highlights/Glow.png'

# 1. Precheck: bron /jci/gui = v74-origineel, doel geen symlink
PRE=$(echo "$LIST" | while read -r M F; do
  [ "$(md5of "/jci/gui/$I/$F")" = "$M" ] || echo "bron /jci/gui/$I/$F wijkt af van v74 ($M)"
  [ -L "$COPY/$I/$F" ] && echo "$COPY/$I/$F is een symlink"
done)
[ -z "$PRE" ] || { echo "$PRE"; fail "precheck faalt (niets gewijzigd)"; }
echo "precheck OK: 12 bronnen in /jci/gui = v74, geen symlinks"

# 2. Terugzetten (alleen waar nodig) + md5 per bestand
OUT=$(echo "$LIST" | while read -r M F; do
  if [ "$(md5of "$COPY/$I/$F")" = "$M" ]; then echo "OK   $F (was al origineel)"; continue; fi
  OLD=$(md5of "$COPY/$I/$F")
  cp "/jci/gui/$I/$F" "$COPY/$I/$F" || { echo "FOUT cp $F"; continue; }
  [ "$(md5of "$COPY/$I/$F")" = "$(md5of "/jci/gui/$I/$F")" ] && echo "OK   $F (teruggezet, was ${OLD:-ontbrak})" || echo "FOUT $F md5 na kopie"
done)
sync
echo "$OUT"
OK=$(echo "$OUT" | grep -c '^OK ')
[ "$OK" = 12 ] || { echo "STOP: $OK van 12 OK -- opnieuw draaien of melden"; exit 2; }

# 3. Volledige map MainMenu: kopie == /jci/gui (beide richtingen), images/b2/ (B2-overlay) uitgezonderd.
#    Draai dit dus vóór een apply (of na een revert): een toegepaste B2-overlay geeft hier terecht een STOP.
D=0
for f in $(cd "$COPY/$MM" && find . -type f); do
  case "$f" in ./images/b2/*) continue;; esac
  [ "$(md5of "$COPY/$MM/$f")" = "$(md5of "/jci/gui/$MM/$f")" ] || { echo "VERSCHIL $MM/${f#./}"; D=$((D+1)); }
done
for f in $(cd "/jci/gui/$MM" && find . -type f); do
  [ -e "$COPY/$MM/$f" ] || { echo "ONTBREEKT in kopie: $MM/${f#./}"; D=$((D+1)); }
done
[ "$D" = 0 ] || { echo "STOP: $D verschil(len) in $MM tussen kopie en /jci/gui (staat er nog een overlay? -> revert eerst)"; exit 2; }
echo "OK: 12/12 PNG's origineel en $MM in de kopie == /jci/gui (images/b2 uitgezonderd)"
exit 0
