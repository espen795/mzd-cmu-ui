#!/bin/sh
# mod.sh - module uiterm (Terminal-item in Applicaties, gui-early v2 gedrag).
# Gedrag overgenomen uit ../gui-early-v74/gui-early.sh (2026-11-27):
#   bind-mount van de gepatchte systemApp.js (a9cdde3e...) over /jci/gui/apps/system/js/systemApp.js
#   + inetd op 127.0.0.1:9997 (na ~20 s, als mzd-inetd.conf er is en inetd niet draait).
# RAM-only; reboot = weg. Faalt altijd open (stock bij elke twijfel).
# Paden als variabele zodat het bb119-harnas ze kan omleiden.
AA_M=${AA_M:-/data_persist/oemplus/guard/modules/uiterm}
TMPD=${TMPD:-/tmp/gui-early}
T=${T:-/jci/gui/apps/system/js/systemApp.js}
MOUNTS=${MOUNTS:-/proc/mounts}
PROC=${PROC:-/proc}
UPTIME=${UPTIME:-/proc/uptime}
RUN=${RUN:-/var/run}
G_LOG=${G_LOG:-}
MODNAME=${MODNAME:-uiterm}
STOCK=383d7e688256e09b825ced9e3eb69ee9     # systemApp.js v74 stock
PATCH=a9cdde3ecde4647183d1e4d6575978a7     # + Terminal-item (v2)
INETD_CONF=${INETD_CONF:-/data_persist/dev/bin/mzd-inetd.conf}
INETD=${INETD:-/usr/sbin/inetd}
INETD_PORT=9997
HEALTHY_AT=180

upg() { read -r u _ < "$UPTIME" 2>/dev/null; _UP=${u%%.*}; }
mlog() { upg; printf '[%s] [%s] %s\n' "${_UP:-0}" "$MODNAME" "$*" >> "${G_LOG:-$AA_M/mod.log}" 2>/dev/null; }
md5g() { _mf="$TMPD/.mg.$$"; mkdir -p "$TMPD" 2>/dev/null; md5sum "$1" > "$_mf" 2>/dev/null || { MD5V=; return 1; }; read -r MD5V _ < "$_mf" 2>/dev/null || MD5V=; rm -f "$_mf" 2>/dev/null; }
mounted() {
    _mp=$1
    while IFS= read -r _ml || [ -n "$_ml" ]; do
        case "$_ml" in *" $_mp "*) return 0 ;; esac
    done < "$MOUNTS" 2>/dev/null
    return 1
}
find_pidg() {
    PIDV=
    for s in "$PROC"/[0-9]*/stat; do
        read -r line < "$s" 2>/dev/null || continue
        case "$line" in
            *"($1) Z "*) continue ;;
            *"($1) "*) PIDV=${line%% *}; return 0 ;;
        esac
    done
    return 1
}

FASE=${1:-check}
T_ARG=${2:-}
upg

case "$FASE" in
check)
    # alleen lezen: doel moet bestaan, niet al gemount, stock-md5 (v74)
    mounted "$T" && { mlog "al gemount -> skip"; exit 1; }
    [ -f "$T" ] || { mlog "doel ontbreekt -> skip"; exit 1; }
    [ -f "$AA_M/payload/systemApp.js.patched" ] || { mlog "payload ontbreekt -> skip"; exit 1; }
    md5g "$T"; [ "$MD5V" = "$STOCK" ] || { mlog "stock-md5 wijkt af ($MD5V) -> skip"; exit 1; }
    exit 0
    ;;
mount)
    mounted "$T" && { mlog "al gemount -> skip"; exit 1; }
    [ -f "$T" ] || { mlog "doel ontbreekt -> stock"; exit 1; }
    md5g "$T"; [ "$MD5V" = "$STOCK" ] || { mlog "stock-md5 wijkt af ($MD5V) -> skip"; exit 1; }
    mkdir -p "$TMPD" 2>/dev/null
    rm -f "$TMPD/systemApp.js" 2>/dev/null
    cp "$AA_M/payload/systemApp.js.patched" "$TMPD/systemApp.js" 2>/dev/null || { mlog "kopie faalt -> stock"; exit 1; }
    md5g "$TMPD/systemApp.js"
    [ "$MD5V" = "$PATCH" ] || { mlog "patch-md5 fout ($MD5V) -> skip"; rm -f "$TMPD/systemApp.js"; exit 1; }
    if mount --bind "$TMPD/systemApp.js" "$T" 2>/dev/null; then
        mlog "systemApp.js bind OK"
        exit 0
    fi
    mlog "bind mislukt -> stock"
    rm -f "$TMPD/systemApp.js" 2>/dev/null
    exit 1
    ;;
verify)
    # mount in /proc/mounts + md5 van het gemount doel = PATCH
    if ! mounted "$T"; then mlog "verify: niet in mounts -> rc1"; exit 1; fi
    md5g "$T"
    if [ "$MD5V" = "$PATCH" ]; then mlog "verify OK ($MD5V)"; exit 0; fi
    umount "$T" 2>/dev/null
    if mounted "$T"; then mlog "verify fail EN umount fail -> rc2"; exit 2; fi
    mlog "verify fail ($MD5V) -> ge-unmount"
    exit 1
    ;;
umount)
    rc=0
    if mounted "$T"; then umount "$T" 2>/dev/null; mounted "$T" && rc=2; fi
    rm -f "$TMPD/systemApp.js" 2>/dev/null
    mlog "umount rc=$rc"
    exit $rc
    ;;
health)
    # gezond = Opera leeft (besluit 2026-11-30 vraag 5: alleen "Opera leeft" voor v2.0)
    t=$T_ARG; case "$t" in ''|*[!0-9]*) upg; t=$_UP ;; esac
    [ "$t" -ge "$HEALTHY_AT" ] || { mlog "health: t=$t < $HEALTHY_AT -> rc3"; exit 3; }
    if find_pidg opera && mounted "$T"; then
        mlog "health OK @${t}s (opera=$PIDV + mount)"
        exit 0
    fi
    mlog "health FAIL @${t}s (opera=$PIDV mount=$([ -n "$T" ] && mounted "$T" && echo ja || echo nee))"
    exit 1
    ;;
fingerprint)
    if mounted "$T"; then
        md5g "$T"
        [ "$MD5V" = "$PATCH" ] && { echo "systemapp:$STOCK:$PATCH"; exit 0; }
    fi
    echo ""
    exit 0
    ;;
start_inetd)
    # losgekoppelde inetd-trigger (zoals gui-early v2: na ~20 s)
    [ -f "$INETD_CONF" ] || exit 0
    # RONDE 2 fix (B2): zoek op de CONF in de cmdline, niet alleen op de procesnaam -
    # een systeem-inetd die NIET op 9997 luistert (andere conf) moet hier NIET op
    # matchen (find_pidg zag elke inetd).
    # Uitrol 03-12: GEEN scan van alle /proc/*/cmdline met tr per proces (~150 forks onder nice 19
    # -> > 3 s budget -> afgebroken, rc 143, inetd nooit gestart). Zoals gui-early v4: 1x pgrep.
    if type pgrep >/dev/null 2>&1; then
        pgrep -f "$INETD_CONF" >/dev/null 2>&1 && { mlog "inetd met deze conf al actief -> skip"; exit 0; }
    fi
    if [ -x "$INETD" ]; then
        # losgekoppeld (setsid): mag niet mee sneuvelen als de timeout-wrapper mod.sh stopt
        if type setsid >/dev/null 2>&1; then
            setsid "$INETD" -e -f "$INETD_CONF" </dev/null >/dev/null 2>&1 &
        else
            "$INETD" -e -f "$INETD_CONF" </dev/null >/dev/null 2>&1 &
        fi
        mlog "inetd gestart (poort $INETD_PORT, conf $INETD_CONF)"
    fi
    exit 0
    ;;
*)
    echo "mod.sh uiterm: onbekende fase '$FASE'" >&2
    exit 1
    ;;
esac
