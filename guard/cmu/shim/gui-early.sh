#!/bin/sh
# gui-early.sh - SHIM voor modulaire boot-guard v2 (CMU v74), ronde 1 (besluit 2026-12-02:
# AA blijft op kit 3.1; de guard start via DEZE regel in kit-aa-early.sh r.65 - de kit
# controleert de inhoud van dit bestand niet, alleen het pad).
# Staat op hetZELFDE pad als de huidige gui-early.sh (/data_persist/dev/gui/gui-early.sh),
# zodat de kit-regel byte-identiek blijft. Taak van de shim (wortel van vertrouwen, miniem):
#   1. uptime <= 120 (niet handmatig op een lopend systeem)
#   2. md5 van guard.sh + guard-lib.sh tegen GUARD.md5
#   3. start: sh guard.sh boot (losgekoppeld, geniced - de boot mag nietWaiting op de guard)
# Klopt iets niet: exit 0 (fail-open).
G=/data_persist/oemplus/guard
MAXUP=120
[ -f /proc/uptime ] || exit 0
read -r u _ < /proc/uptime 2>/dev/null
[ -n "$u" ] || exit 0
u=${u%%.*}
case "$u" in ''|*[!0-9]*) exit 0 ;; esac
[ "$u" -le "$MAXUP" ] || exit 0
[ -f "$G/guard.sh" ] && [ -f "$G/guard-lib.sh" ] && [ -f "$G/GUARD.md5" ] || exit 0
# RONDE 2 fix (B1): GEEN awk - bb1.19-awk geeft bij een TOEWIJZING in het patroon
# (`$2 = "guard.sh"`) lege uitvoer met rc 0, dus exp_g was leeg en de shim exitte 0
# ZONDER de guard te starten (fail-open, maar Terminal verdween mee). Nu een read-lus:
# 0 forks, geen awk-dialect, vergelijkt echt (==).
exp_g=; exp_l=
while read -r h f; do
    case "$f" in
        guard.sh|*/guard.sh) exp_g=$h ;;
        guard-lib.sh|*/guard-lib.sh) exp_l=$h ;;
    esac
done < "$G/GUARD.md5" 2>/dev/null
[ -n "$exp_g" ] && [ -n "$exp_l" ] || exit 0
ag=$(md5sum "$G/guard.sh" 2>/dev/null | cut -d' ' -f1)
al=$(md5sum "$G/guard-lib.sh" 2>/dev/null | cut -d' ' -f1)
[ "$ag" = "$exp_g" ] || exit 0
[ "$al" = "$exp_l" ] || exit 0
# 2026-12-04 (Fable S.C-7, late kit-start): dmesg-vangnet. De shim start normaal op
# 10-12 s; draait hij op uptime > 15 s, dan was de boot laat (kit/insmod-hang) en is er
# geen dmesg van zo'n boot (Fable S.B2). Vang dan eenmalig de kernelbuffer:
#   dmesg > $G/log/late-<seq>.dmesg   (1 fork)
# Max 3 bestanden; bij de 4e de oudste (laagste nummer) weg. Tellen via glob-lus
# (0 forks), alleen rm bij rotatie. Nooit de boot vertragen of laten falen: alles
# 2>/dev/null, en een mislukte dmesg (leeg bestand) schaadt niet.
if [ "$u" -gt 15 ] && [ -d "$G/log" ]; then
    _dn=0; _dmax=0
    for _f in "$G"/log/late-*.dmesg; do
        [ -e "$_f" ] || continue
        _dn=$((_dn + 1))
        _b=${_f##*/}; _b=${_b#late-}; _b=${_b%.dmesg}
        case "$_b" in ''|*[!0-9]*) continue ;; esac
        [ "$_b" -gt "$_dmax" ] && _dmax=$_b
    done 2>/dev/null
    if [ "$_dn" -ge 3 ]; then
        _dmin=$_dmax
        for _f in "$G"/log/late-*.dmesg; do
            [ -e "$_f" ] || continue
            _b=${_f##*/}; _b=${_b#late-}; _b=${_b%.dmesg}
            case "$_b" in ''|*[!0-9]*) continue ;; esac
            [ "$_b" -lt "$_dmin" ] && _dmin=$_b
        done 2>/dev/null
        rm -f "$G/log/late-$_dmin.dmesg" 2>/dev/null
    fi
    dmesg > "$G/log/late-$((_dmax + 1)).dmesg" 2>/dev/null
fi
# losgekoppeld, NIET geniced (uitrol 03-12: onder nice 19 kwam de boot-fase pas na de mount-grens
# van 20 s aan de beurt). De boot-fase is kort (< 60 processen, geen globale sync); de watch
# daarna start de guard zelf wel geniced.
if type setsid >/dev/null 2>&1; then
    setsid /bin/sh "$G/guard.sh" boot </dev/null >/dev/null 2>&1 &
else
    /bin/sh "$G/guard.sh" boot </dev/null >/dev/null 2>&1 &
fi
exit 0
