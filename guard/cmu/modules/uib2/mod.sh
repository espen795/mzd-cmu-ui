#!/bin/sh
# mod.sh - module uib2 (OEM+ B2 UI, volledige kopie over /jci/gui, variant A).
# RONDE 2c (BLOCKER uib2-payload, besluit 2026-12-03): de module-payload in de repo is ALLEEN
# de overlay (payload/overlay/). De VOLLEDIGE boom wordt OP DE CMU opgebouwd bij install/arm
# (g_build_uib2_tree in guard-lib.sh, aangeroepen door guard-install.sh en guard-status.sh arm):
#   cp -a /jci/gui -> $AA_M/gui, daarna overlay erover, daarna MANIFEST-GUI.md5 van de hele boom.
# Deze mod.sh mount NIET meer payload/gui maar $AA_M/gui (de volledige kopie).
# Gedrag overgenomen uit ../ui-oemplus-inject-v2.0 (mount_inject.sh v1.0): bind-mount van de
# VOLLEDIGE kopie over /jci/gui (RAM-only; reboot = weg). De kopie bevat de Terminal-patch
# (systemApp.js = a9cdde3e...), dus als uib2 gemount is, mount uiterm NOOIT (een eigenaar van
# systemApp.js per boot - exclusie handled in guard.sh, claim /jci/gui vs claim systemApp.js).
# Faalt altijd open (stock bij elke twijfel).
AA_M=${AA_M:-/data_persist/oemplus/guard/modules/uib2}
TMPD=${TMPD:-/tmp/uib2}
T=${T:-/jci/gui}                              # doel: de hele gui-boom
SRC=${SRC:-$AA_M/gui}                         # bron: de VOLLEDIGE kopie (niet de overlay!)
MOUNTS=${MOUNTS:-/proc/mounts}
PROC=${PROC:-/proc}
UPTIME=${UPTIME:-/proc/uptime}
G_LOG=${G_LOG:-}
MODNAME=${MODNAME:-uib2}
# Beweisbestand overlay (zoals mount_inject.sh PROOF): moet na de mount via /jci/gui leesbaar zijn
PROOF=apps/ecoenergy/oemplus/OemplusInject.js
PROOF_MD5=542ba3fd6892ebd2d31362ce41fd348d
# T5 (o@m fixronde 2026-12-03): TWEEDE bewijsbestand = het belangrijkste bestand van de uib2-kopie,
# het gegenereerde samengevoegde MainMenuCtrl.js (statisch B2 + vangnet). Een corrupte kopie op de
# CMU wordt zo bij elke mount fataal (verify -> unmount), niet alleen bij het armeren via MANIFEST.
PROOF2=apps/system/controls/MainMenu/js/MainMenuCtrl.js
PROOF2_MD5=30fbb3c3a0af8b01954b09a0f3cdd8d0
# Stock-bewijsbestand (stap0_v74.sh v74-md5): index.html moet via /jci/gui leesbaar zijn met
# exact de v74-md5 - bewijs dat de kopie de VOLLEDIGE boom bevat (niet alleen de overlay).
STOCK=index.html
STOCK_MD5=0ad187b787e242953a9a7612f55bfcfb
MEMINFO=${MEMINFO:-/proc/meminfo}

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
memfree() {  # zet MEMFREE (kB) - 0 forks
    MEMFREE=0
    while IFS= read -r _ml || [ -n "$_ml" ]; do
        case "$_ml" in MemFree:*)
            MEMFREE=${_ml#MemFree:}
            # RONDE 2b (harnas): busybox 1.19 ash ${MEMFREE%% *} op " 100000 kB" levert LEEG
            # (%% * matcht bij de leading space). Eerst leading spaces eraf, dan tot eerste spatie.
            while [ ${#MEMFREE} -gt 0 ]; do case "$MEMFREE" in ' '*) MEMFREE=${MEMFREE# } ;; *) break ;; esac; done
            MEMFREE=${MEMFREE%% *}
            ;; esac
    done < "$MEMINFO" 2>/dev/null
    case "$MEMFREE" in ''|*[!0-9]*) MEMFREE=0 ;; esac
}

FASE=${1:-check}
T_ARG=${2:-}
upg

case "$FASE" in
check)
    # alleen lezen (RONDE 2c): /jci/gui niet al gemount, VOLLEDIGE kopie-map bestaat met
    # index.html + bewijsbestand, geheugen >= 40 MB (mount_inject precheck 4)
    mounted "$T" && { mlog "al gemount -> skip"; exit 1; }
    [ -d "$SRC" ] || { mlog "kopie $SRC ontbreekt -> skip"; exit 1; }
    [ -f "$SRC/$STOCK" ] || { mlog "$STOCK ontbreekt in kopie (geen volledige boom) -> skip"; exit 1; }
    [ -f "$SRC/$PROOF" ] || { mlog "bewijsbestand ontbreekt in kopie -> skip"; exit 1; }
    [ -f "$SRC/$PROOF2" ] || { mlog "tweede bewijsbestand $PROOF2 ontbreekt in kopie -> skip"; exit 1; }
    memfree
    [ "$MEMFREE" -ge 40000 ] || { mlog "MemFree ${MEMFREE} kB < 40 MB -> skip"; exit 1; }
    exit 0
    ;;
mount)
    mounted "$T" && { mlog "al gemount -> skip"; exit 1; }
    memfree
    [ "$MEMFREE" -ge 40000 ] || { mlog "MemFree ${MEMFREE} kB < 40 MB -> stock"; exit 1; }
    if mount --bind "$SRC" "$T" 2>/dev/null; then
        mlog "gui bind OK ($SRC)"
        exit 0
    fi
    mlog "bind mislukt -> stock"
    exit 1
    ;;
verify)
    # mount in /proc/mounts + BEIDE bewijsbestanden via /jci/gui leesbaar met de juiste md5:
    # overlay-bewijs (OemplusInject.js) EN stock-bestand (index.html v74-md5, stap0_v74.sh)
    if ! mounted "$T"; then mlog "verify: niet in mounts -> rc1"; exit 1; fi
    [ -f "$T/$STOCK" ] || { umount "$T" 2>/dev/null; mounted "$T" && { mlog "verify: $STOCK ontbreekt EN umount fail -> rc2"; exit 2; }; mlog "verify: $STOCK niet leesbaar -> ge-unmount"; exit 1; }
    md5g "$T/$STOCK"
    if [ -n "$STOCK_MD5" ] && [ "$MD5V" != "$STOCK_MD5" ]; then
        umount "$T" 2>/dev/null
        if mounted "$T"; then mlog "verify: $STOCK md5 $MD5V fout EN umount fail -> rc2"; exit 2; fi
        mlog "verify: $STOCK md5 $MD5V != v74 -> ge-unmount"
        exit 1
    fi
    [ -f "$T/$PROOF" ] || { umount "$T" 2>/dev/null; mounted "$T" && { mlog "verify fail EN umount fail -> rc2"; exit 2; }; mlog "verify: bewijsbestand niet leesbaar -> ge-unmount"; exit 1; }
    md5g "$T/$PROOF"
    if [ -n "$PROOF_MD5" ] && [ "$MD5V" != "$PROOF_MD5" ]; then
        umount "$T" 2>/dev/null
        if mounted "$T"; then mlog "verify fail ($MD5V) EN umount fail -> rc2"; exit 2; fi
        mlog "verify fail ($MD5V) -> ge-unmount"
        exit 1
    fi
    # T5: tweede bewijsbestand (MainMenuCtrl.js, het samengevoegde Fable-B bestand)
    [ -f "$T/$PROOF2" ] || { umount "$T" 2>/dev/null; mounted "$T" && { mlog "verify: $PROOF2 niet leesbaar EN umount fail -> rc2"; exit 2; }; mlog "verify: $PROOF2 niet leesbaar -> ge-unmount"; exit 1; }
    md5g "$T/$PROOF2"
    if [ -n "$PROOF2_MD5" ] && [ "$MD5V" != "$PROOF2_MD5" ]; then
        umount "$T" 2>/dev/null
        if mounted "$T"; then mlog "verify fail $PROOF2 ($MD5V) EN umount fail -> rc2"; exit 2; fi
        mlog "verify fail $PROOF2 ($MD5V) -> ge-unmount"
        exit 1
    fi
    mlog "verify OK (${STOCK}=${STOCK_MD5:0:8} + ${PROOF}=${PROOF_MD5:0:8} + ${PROOF2}=${PROOF2_MD5:0:8})"
    exit 0
    ;;
umount)
    rc=0
    if mounted "$T"; then umount "$T" 2>/dev/null; mounted "$T" && rc=2; fi
    mlog "umount rc=$rc"
    exit $rc
    ;;
health)
    # gezond = Opera leeft + /jci/gui gemount (zelfde criterium als uiterm; uib2 is de UI)
    t=$T_ARG; case "$t" in ''|*[!0-9]*) upg; t=$_UP ;; esac
    [ "$t" -ge 180 ] || { mlog "health: t=$t < 180 -> rc3"; exit 3; }
    if find_pidg opera && mounted "$T"; then
        mlog "health OK @${t}s (opera=$PIDV + /jci/gui mount)"
        exit 0
    fi
    mlog "health FAIL @${t}s"
    exit 1
    ;;
fingerprint)
    # fp = md5 van het bewijsbestand via /jci/gui (identificeert de gemount kopie)
    if mounted "$T" && [ -f "$T/$PROOF" ]; then
        md5g "$T/$PROOF"
        echo "uib2:$MD5V"
        exit 0
    fi
    echo ""
    exit 0
    ;;
build)
    # RONDE 2c: NIET tijdens boot aanroepen (besluit 03-12) - alleen via guard-install.sh /
    # guard-status.sh arm (g_build_uib2_tree). Hier als no-op met rc 1 zodat een aanroep
    # tijdens boot faalt open (stock) in plaats van de boom te overschrijven.
    mlog "build geweigerd tijdens mod.sh (alleen install/arm)"
    exit 1
    ;;
*)
    echo "mod.sh uib2: onbekende fase '$FASE'" >&2
    exit 1
    ;;
esac
