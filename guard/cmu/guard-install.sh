#!/bin/sh
# guard-install.sh - installeer/upgrade de modulaire boot-guard v2 OP DE CMU (via SSH).
# Schrijft NOOIT naar de rootfs: de bestaande hook in usb_drivers.sh blijft byte-identiek.
# Stappen (S1 uit het ontwerp):
#   1. staging naar /data_persist/oemplus/guard.stage/ + manifest-controle (md5sum -c GUARD.md5)
#   2. atomaire placing per bestand (cp -> .aanew -> md5 -> mv)
#   3. shim: NIET automatisch activeren - aparte gate van the owner. Deze install plaatst alleen
#      de guard-map. De shim (shim/gui-early.sh) plaatst de operator handmatig op het
#      gui-early-pad (AA-kit blijft leidend via aa-early.sh):
#        cp $G/shim/gui-early.sh /data_persist/dev/gui/gui-early.sh.new
#        mv /data_persist/dev/gui/gui-early.sh /data_persist/dev/gui/gui-early.sh.stock
#        mv /data_persist/dev/gui/gui-early.sh.new /data_persist/dev/gui/gui-early.sh
#   4. state initialiseren als die nog niet bestaat (alle modules off)
#  M5 (review 2026-12-01): bij herinstallatie/upgrade blijven guard.state + .bak + log/ BEHOUDEN -
#  state/ en log/ worden voor de mv naar .old uit de oude map in de stage gezet.
#  Alleen bij expliciete `--reset` wordt state gewist (alles off).
#  Ronde 1 (besluit 2026-12-02): schaduwmodus verwijderd - AA blijft op kit 3.1, de guard
#  wordt gestart via de bestaande gui-early-regel in kit-aa-early.sh (r.65).
# Gebruik: sh guard-install.sh [--reset] <stage-dir>   (stage-dir bevat cmu/ van deze repo)
G=/data_persist/oemplus/guard
AA=/data_persist/dev/aa
RESET=0
[ "$1" = "--reset" ] && { RESET=1; shift; }
STAGE=${1:-}
[ -n "$STAGE" ] && [ -f "$STAGE/cmu/guard.sh" ] || { echo "gebruik: sh guard-install.sh [--reset|--shadow] <pad-naar-guard-v2>"; exit 1; }
SRC=$STAGE/cmu

# manifest van de te plaatsen bestanden
FILES="guard.sh guard-lib.sh guard-status.sh guard-install.sh guard-uninstall.sh guard-preflight.sh guard.conf GUARD.md5"
for f in $FILES; do [ -f "$SRC/$f" ] || { echo "ontbreekt in stage: $f"; exit 1; }; done
[ -d "$SRC/modules" ] || { echo "modules/ ontbreekt in stage"; exit 1; }

DST=$G
STG=$G.stage
rm -rf "$STG" 2>/dev/null
mkdir -p "$STG" 2>/dev/null || { echo "kan $STG niet aanmaken"; exit 1; }
cp -r "$SRC/." "$STG/" 2>/dev/null || { echo "kopieren naar stage mislukt"; exit 1; }
# M5: state + log uit de bestaande installatie meenemen naar de stage (behouden bij upgrade)
if [ "$RESET" -eq 0 ] && [ -d "$G" ]; then
    mkdir -p "$STG/state" "$STG/log" 2>/dev/null
    [ -f "$G/state/guard.state" ] && cp "$G/state/guard.state" "$STG/state/" 2>/dev/null
    [ -f "$G/state/guard.state.bak" ] && cp "$G/state/guard.state.bak" "$STG/state/" 2>/dev/null
    [ -f "$G/state/OFF" ] && cp "$G/state/OFF" "$STG/state/" 2>/dev/null
    for lf in "$G"/log/*; do [ -f "$lf" ] && cp "$lf" "$STG/log/" 2>/dev/null; done
fi

# manifest-controle in staging: GUARD.md5 moet kloppen met de zojuist gekopieerde bestanden
( cd "$STG" && md5sum -c GUARD.md5 >/dev/null 2>&1 ) || { echo "GUARD.md5 klopt niet in stage -> afgebroken"; rm -rf "$STG"; exit 1; }
# per-module manifest
for d in "$STG"/modules/*/; do
    [ -f "$d/MANIFEST.md5" ] || { echo "module ${d} heeft geen MANIFEST.md5"; rm -rf "$STG"; exit 1; }
    ( cd "$d" && md5sum -c MANIFEST.md5 >/dev/null 2>&1 ) || { echo "module $d MANIFEST faalt"; rm -rf "$STG"; exit 1; }
done
# RONDE 2c (BLOCKER uib2-payload, besluit 2026-12-03): tree-modules (payload/overlay, bv. uib2)
# krijgen hun VOLLEDIGE gui-kopie NIET mee in de staging - die wordt OP DE CMU opgebouwd na
# het plaatsen (uit de stock /jci/gui + overlay), zie onderaan. Oude gui-kopie bij upgrade
# meenemen zodat arm niet opnieuw hoeft te bouwen als die nog geldig is.
for d in "$STG"/modules/*/; do
    [ -d "$d/payload/overlay" ] || continue
    if [ -d "$G/modules/$(basename $d)/gui" ] && [ -f "$G/modules/$(basename $d)/MANIFEST-GUI.md5" ]; then
        cp -a "$G/modules/$(basename $d)/gui" "$d/gui" 2>/dev/null
        cp "$G/modules/$(basename $d)/MANIFEST-GUI.md5" "$d/" 2>/dev/null
    fi
done
# syntax-controle
for s in "$STG"/guard.sh "$STG"/guard-lib.sh "$STG"/guard-status.sh "$STG"/guard-install.sh "$STG"/guard-uninstall.sh "$STG"/guard-preflight.sh "$STG"/shim/gui-early.sh "$STG"/modules/*/mod.sh; do
    [ -f "$s" ] || continue
    sh -n "$s" 2>/dev/null || { echo "syntaxfout in $s"; rm -rf "$STG"; exit 1; }
done

# atomaire placing: oude guard-map als .old bewaren, nieuwe map erover (mv is atomair per dir-naam)
mkdir -p "$G/.." 2>/dev/null
if [ -d "$G" ]; then
    rm -rf "$G.old" 2>/dev/null
    mv "$G" "$G.old" 2>/dev/null || { echo "kan oude guard niet wegzetten"; rm -rf "$STG"; exit 1; }
fi
mv "$STG" "$G" 2>/dev/null || { echo "plaatsen mislukt"; [ -d "$G.old" ] && mv "$G.old" "$G"; exit 1; }
sync

# state initialiseren als die nog niet bestaat
mkdir -p "$G/state" "$G/log" 2>/dev/null
if [ ! -f "$G/state/guard.state" ]; then
    if [ "$RESET" -eq 1 ]; then rm -f "$G/state/guard.state.bak" "$G/state/OFF" 2>/dev/null; rm -rf "$G/log"/* 2>/dev/null; fi
    # leeg state-bestand met seq=0 en end-telling
    tmp=$G/state/guard.state.new
    n=0
    for d in "$G"/modules/*/; do
        [ -d "$d" ] || continue
        # RONDE 2 fix (B1): geen awk-toewijzing (`$1="name"` is in bb1.19-awk een
        # toewijzing, geen vergelijking) - read-lus, 0 forks, vergelijkt echt.
        mod=
        while IFS='=' read -r k v || [ -n "$k" ]; do
            [ "$k" = name ] && { mod=$v; break; }
            k=
        done < "$d/module.conf" 2>/dev/null
        case "$mod" in ''|*[!a-z0-9-]*) continue ;; esac
        echo "mod.$mod.mode=off" >> "$tmp"; n=$((n+1))
    done
    echo "seq=0" >> "$tmp"; n=$((n+1))
    n=$((n+1))   # end= regel zelf meetellen
    echo "end=$n" >> "$tmp"
    mv "$tmp" "$G/state/guard.state" 2>/dev/null && sync
fi
# GUARD.md5 verifieren na placing
( cd "$G" && md5sum -c GUARD.md5 >/dev/null 2>&1 ) && echo "guard v2 geinstalleerd in $G (oude map: $G.old)" || echo "LET OP: GUARD.md5 na placing niet OK"
echo "state: $( [ -f "$G/state/guard.state" ] && echo 'behouden/geinitialiseerd' || echo 'GEEN' )$( [ "$RESET" = 1 ] && echo ' (--reset: gewist)' )"

# ---- S2 (ronde 1, besluit 2026-12-02): VERWIJDERD ----------------------------------------
# Schaduwmodus vervalt (Fable S.3.4 + owner decision: AA blijft op kit 3.1, guard alleen UI,
# gestart via de bestaande gui-early-regel in kit-aa-early.sh r.65). Er wordt NIETS meer in
# aa-early.sh ingevoegd. Uninstall --shadow-off is navenant een no-op (zie guard-uninstall.sh).

echo "Volgende stap (aparte gate): shim op het gui-early-pad plaatsen, bv:"
echo "  cp $G/shim/gui-early.sh /data_persist/dev/gui/gui-early.sh.new && mv /data_persist/dev/gui/gui-early.sh /data_persist/dev/gui/gui-early.sh.stock && mv /data_persist/dev/gui/gui-early.sh.new /data_persist/dev/gui/gui-early.sh"

# ---- RONDE 2c: tree-modules - volledige gui-kopie OP DE CMU opbouwen (NOOIT tijdens boot) ---
# Voor elke module met payload/overlay (uib2): cp -a /jci/gui -> $G/modules/<m>/gui, overlay
# erover, kopie verifieren (== stock + overlay) en MANIFEST-GUI.md5 schrijven. Bij falen:
# module blijft geinstalleerd maar arm weigert (guard-status.sh arm controleert de kopie).
G_JCI=${G_JCI:-/jci}
G_TMP=${G_TMP:-/tmp/oemplus/guard}
G_MOUNTS=${G_MOUNTS:-/proc/mounts}
mkdir -p "$G_TMP" 2>/dev/null
. "$G/guard-lib.sh" 2>/dev/null
g_load_modules >/dev/null 2>&1
# LET OP: guard-lib-functies gebruiken zelf $d/$m (POSIX sh, geen local) -> eigen lusvariabelen
for _td in "$G"/modules/*/; do
    _td=${_td%/}
    [ -d "$_td/payload/overlay" ] || continue
    _tm=${_td##*/}
    if [ -f "$_td/MANIFEST-GUI.md5" ] && g_check_uib2_tree "$_td"; then
        echo "tree-module $_tm: bestaande gui-kopie geldig (MANIFEST-GUI.md5) - behouden"
    elif g_build_uib2_tree "$_td"; then
        echo "tree-module $_tm: gui-kopie opgebouwd uit $G_JCI/gui + overlay (MANIFEST-GUI.md5 geschreven)"
    else
        echo "LET OP: tree-module $_tm gui-kopie NIET opgebouwd - arm $_tm wordt geweigerd tot handmatig herstel"
    fi
done
