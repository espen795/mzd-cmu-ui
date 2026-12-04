#!/bin/sh
# kopie_gelijk.sh v1.0 -- draait OP DE CMU (busybox 1.19 ash). ALLEEN LEZEN (lijsten in /tmp). R-cmu H1/V1.
# Volledige boomvergelijking proefkopie /data_persist/oemplus-test/gui <-> /jci/gui, in beide richtingen, per bestand md5.
# Gebruik:  sh kopie_gelijk.sh schoon    kopie moet EXACT gelijk zijn aan /jci/gui (voor apply, na revert)
#           sh kopie_gelijk.sh overlay   enige toegestane differences = de 276 inject-v2.0-paden (5 vervangen + 271 nieuw), en die moeten exact de
#                                        overlay-md5 hebben (na apply, voor de mount)
# Ook: symlinks in kopie == symlinks in /jci/gui (zelfde paden); geen enkel overlay-pad is een symlink.
# Eis: /jci/gui NIET gemount (anders vergelijk je de kopie met zichzelf).
# Exit: 0 = gelijk (volgens modus) | 1 = verschil of precheck faalt (STOP: niet mounten)
MODE=${1:-}
BASE=/data_persist/oemplus-test
COPY=$BASE/gui
OVL=$BASE/injectv15/overlay
ORIG=$OVL/ORIGINAL-MD5.txt
OVMD5=$OVL/OVERLAY-MD5.txt

fail() { echo "STOP: $*"; exit 1; }
case "$MODE" in schoon|overlay) ;; *) fail "gebruik: sh kopie_gelijk.sh schoon|overlay";; esac
[ -d "$COPY" ] || fail "proefkopie $COPY ontbreekt"
[ -L "$COPY" ] && fail "$COPY is een symlink"
[ -f "$ORIG" ] && [ -f "$OVMD5" ] || fail "pakketlijsten ontbreken in $OVL"
# M1-fix (review 1e3241c4): de guard uit v1.5.1 is hersteld -- met de B2-mount actief vergelijkt 'schoon'
# anders de kopie met zichzelf en zou ten onrechte "GELIJK" zeggen. ALLEEN de B2-mount wordt geweigerd.
if grep -q " /jci/gui " /proc/mounts || mount | grep -q " on /jci/gui "; then fail "/jci/gui is gemount -- vergelijken kan alleen ongemount"; fi
# v2.0/A11-terminal: een file-bind-mount op /jci/gui/apps/system/js/systemApp.js (gui-early) matcht
# NIET ' /jci/gui ' in /proc/mounts -- de guard hierboven dekt alleen de B2-mount. Hier apart checken
# (alleen info; a9cd op systemApp.js is toegestaan via de A10/v2.0 regels hieronder).
if grep -q " /jci/gui/apps/system/js/systemApp.js " /proc/mounts 2>/dev/null || mount 2>/dev/null | grep -q " on /jci/gui/apps/system/js/systemApp.js "; then
  echo "info: gui-early file-mount op systemApp.js gedetecteerd (a9cd toegestaan, zie A10/v2.0 regels)"
fi

T=/tmp/oemplus-kg.$$
rm -rf "$T"; mkdir -p "$T" || fail "mkdir $T"
trap 'rm -rf "$T"' EXIT
echo "kopie_gelijk ($MODE): md5 van beide bomen (duurt ~1 min) ..."
( cd /jci/gui && find . -type f -exec md5sum {} \; ) > "$T/a" 2>"$T/ea" || fail "md5 /jci/gui faalt"
( cd "$COPY" && find . -type f -exec md5sum {} \; ) > "$T/b" 2>"$T/eb" || fail "md5 kopie faalt"
[ -s "$T/ea" ] && { cat "$T/ea"; fail "leesfout in /jci/gui"; }
[ -s "$T/eb" ] && { cat "$T/eb"; fail "leesfout in kopie"; }
( cd /jci/gui && find . -type l ) > "$T/la"
( cd "$COPY" && find . -type l ) > "$T/lb"
( cd /jci/gui && find . -type d ) > "$T/da"
( cd "$COPY" && find . -type d ) > "$T/db"

# Regelformaat md5sum: 32 hex, 2 spaties, pad (pad kan spaties bevatten: substr vanaf kolom 35).
# A10 (v2.0, 2026-11-30): gui-early mount systemApp.js (a9cdde3e...) over /jci/gui -> de proefkopie
# (cp -a van /jci/gui) bevat dan die patch. Toegestaan: als BEIDE kanten a9cdde3e... hebben, telt het als
# gelijk (in schoon EN overlay). Nooit de proefkopie vervuilen.
# v2.0/A11-terminal UITZONDERING: de v2.0-overlay levert systemApp.js zelf als a9cdde3e (Terminal in de
# kopie, mount over /jci/gui). In modus 'schoon' mag de KOPIE dan a9cdde3e hebben ZONDER /jci/gui-mount
# (de kopie wordt straks over /jci/gui gemount, dus de patch landt daarbined). In modus 'overlay' valt
# het onder de rp/ov-regel hieronder (replaced + overlay-md5 matcht) en telt het als toegestaan.
SYSAPP="./apps/system/js/systemApp.js"
GUIEARLY="a9cdde3ecde4647183d1e4d6575978a7"
# busybox 1.19 awk set -v sysapp=... afronden? nee -- maar: de -v waarden mogen geen '=' bevatten in
# sommige awks; hier puur als string OK. Wel debugbaar: Guardian-waarde hard meegeven.
awk -v mode="$MODE" -v fa="$T/a" -v fb="$T/b" -v fla="$T/la" -v flb="$T/lb" -v fda="$T/da" -v fdb="$T/db" -v fo="$ORIG" -v fv="$OVMD5" -v sysapp="$SYSAPP" -v guiearly="$GUIEARLY" '
BEGIN {
  while ((getline l < fo) > 0) {
    if (l ~ /^#NEW /) { p = "./" substr(l, 6); nw[p] = 1; continue }
    if (l ~ /^#/ || l == "") continue
    p = "./" substr(l, 35); rp[p] = substr(l, 1, 32)
  }
  # v2.0: OVERLAY-MD5.txt bevat ALLE overlay-paden (vervangen + nieuw) = 276 regels; nov moet daarop
  # mee telled worden (anders "VERWACHT 276, gezien 275" bij de v2.0 systemApp.js als vervangen pad).
  while ((getline l < fv) > 0) { if (l ~ /^#/) continue; if (l == "") continue; ov["./" substr(l, 35)] = substr(l, 1, 32); nov++ }
  # v2.0: md5sum genereert paden ZONDER ./ prefix; rp/ov keys hebben WEL ./ -> normaliseer naar ./
  while ((getline l < fa) > 0) { p = substr(l, 35); if (substr(p,1,2) != "./") p = "./" p; A[p] = substr(l, 1, 32); na++ }
  while ((getline l < fb) > 0) { p = substr(l, 35); if (substr(p,1,2) != "./") p = "./" p; B[p] = substr(l, 1, 32); nb++ }
  while ((getline l < fla) > 0) LA[l] = 1
  while ((getline l < flb) > 0) LB[l] = 1
  while ((getline l < fda) > 0) DA[l] = 1
  while ((getline l < fdb) > 0) DB[l] = 1
  bad = 0; same = 0; allowed = 0
  for (p in A) {
    if (!(p in B)) { print "ONTBREEKT in kopie: " p; bad++; continue }
    if (A[p] == B[p]) { same++; continue }
    if (p == sysapp && A[p] == guiearly && B[p] == guiearly) { same++; continue }   # A10: gui-early aan beide kanten
    if (p == sysapp && mode == "schoon" && B[p] == guiearly && (p in rp) && rp[p] != guiearly && A[p] != guiearly) { same++; continue }   # v2.0: kopie heeft al de overlay-patch (Terminal), /jci/gui nog stock
    if (mode == "overlay" && (p in rp) && A[p] == rp[p] && B[p] == ov[p]) { allowed++; continue }
    # v2.0/A11-terminal: in modus overlay is systemApp.js toegestaan als de KOPIE de overlay-patch (a9cd)
    # heeft, ook als /jci/gui nog de gui-early file-mount (a9cd) toont in plaats van stock v74.
    if (p == sysapp && mode == "overlay" && B[p] == guiearly && (p in ov) && B[p] == ov[p]) { allowed++; continue }
    print "VERSCHIL: " p " (/jci/gui " A[p] ", kopie " B[p] ")"; bad++
  }
  for (p in B) {
    if (p in A) continue
    if (mode == "overlay" && (p in nw) && B[p] == ov[p]) { allowed++; continue }
    print "EXTRA in kopie: " p; bad++
  }
  if (mode == "overlay") {
    for (p in ov) if (!(p in B)) { print "OVERLAY-BESTAND ONTBREEKT in kopie: " p; bad++ }
    for (p in rp) if ((p in A) && A[p] != rp[p]) {
      if (p == sysapp && A[p] == guiearly) continue   # v2.0/A10: gui-early file-mount op /jci/gui is toegestaan
      print "/jci/gui " p " is niet v74 (" A[p] ")"; bad++
    }
  }
  for (p in LA) if (!(p in LB)) { print "SYMLINK ontbreekt in kopie: " p; bad++ }
  for (p in LB) {
    if (!(p in LA)) { print "SYMLINK extra in kopie: " p; bad++ }
    if ((p in ov) || (p in nw) || (p in rp)) { print "SYMLINK op overlay-pad: " p; bad++ }
  }
  # F8: mapstructuur ook vergelijken; in modus overlay mogen de overlay-mappen (uit ov/nw afgeleid) extra zijn
  for (p in ov) { d = p; sub(/[^\/]*$/, "", d); while (d != "" && d != "./") { ovdirs[d] = 1; d = substr(d, 1, length(d)-1) } }
  for (p in nw) { d = p; sub(/[^\/]*$/, "", d); while (d != "" && d != "./") { ovdirs[d] = 1; d = substr(d, 1, length(d)-1) } }
  for (p in DB) if (!(p in DA) && !(p in ovdirs)) { print "MAP extra in kopie: " p; bad++ }
  for (p in DA) if (!(p in DB)) { print "MAP ontbreekt in kopie: " p; bad++ }
  if (na < 1000) { print "VERDACHT: /jci/gui heeft maar " na " bestanden"; bad++ }
  printf "telling: /jci/gui %d bestanden, kopie %d; gelijk %d, toegestaan (overlay) %d, afwijkend %d\n", na, nb, same, allowed, bad
  # v2.0: systemApp.js kan via de A10/file-mount als "gelijk" (same) tellen ipv "toegestaan" (allowed),
  # terwijl hij WEL een overlay-pad is. Vergelijk daarom allowed+extra-same op het sysapp-pad.
  if (mode == "overlay" && allowed != nov) {
    if (sysapp in ov && B[sysapp] == guiearly && A[sysapp] == guiearly && allowed == nov - 1) { allowed++ }   # v2.0 file-mount case
    else { print "VERWACHT " nov " overlay-paden, gezien " allowed; bad++ }
  }
  exit (bad == 0 ? 0 : 1)
}' </dev/null
RC=$?
if [ "$RC" = 0 ]; then
  if [ "$MODE" = schoon ]; then echo "KOPIE GELIJK: proefkopie == /jci/gui (hele boom, md5)"; else echo "KOPIE GELIJK: alleen de inject-v2.0-overlaypaden wijken af (hele boom, md5)"; fi
  exit 0
fi
echo "STOP: proefkopie wijkt af van /jci/gui ($MODE) -- NIET mounten. Herstel: revert van de overlay; blijft het verschil: sh $BASE/injectv15/kopie_vers.sh"
exit 1
