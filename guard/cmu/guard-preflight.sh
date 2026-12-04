#!/bin/sh
# guard-preflight.sh - READ-ONLY applet-check OP DE CMU voor installatie van guard-v2 (M8).
# Draait NIETS uit, mount NIETS, schrijft NIETS (alleen stdout). Weigert (exit 1) als een
# applet dat guard.sh/guard-lib.sh/mod.sh nodig heeft ontbreekt - in dat geval moet de code
# een fallback gebruiken (g_run_timed/g_start_bg) of de installatie stoppen.
#
# Bron applet-lijst: CMU v74 rootfs-image busybox @ 0x5b000 = BusyBox v1.19.2 (2017-03-31),
# 90 applet-symlinks in de MAST-naamtabel (knowledge-base/05-binaries/BINARY-MAP.md S.2/S.3).
# De applet-naamtabel in de binary bevat o.a.: timeout setsid usleep cmp tr cut sleep kill
# (geverifieerd uit de binary-strings van het v74-image). Een naam in de tabel is nog geen
# garantie dat het applet gecompileerd is - vandaar deze runtime-check.
#
# Gebruik (op de CMU via SSH): sh /data_persist/oemplus/guard/guard-preflight.sh
# Exit: 0 = alle applets OK (of fallback beschikbaar); 1 = ontbrekend applet EN geen fallback.
G=${G_ROOT:-/data_persist/oemplus/guard}
RC=0
say() { echo "preflight: $*"; }
# P-2 (review 2026-12-01): busybox 1.19 ash heeft GEEN `command` builtin - gebruik g_has_applet
# uit guard-lib.sh (type + busybox --list), anders meldt preflight elk applet als MISSING.
. "$G/guard-lib.sh" 2>/dev/null || . "${G_LIB:-/data_persist/oemplus/guard/guard-lib.sh}"

# applets die guard-v2 direct gebruikt (naast ash-builtins)
NEED="md5sum grep sed awk tr cut sort wc tail head cat echo printf basename dirname readlink cp mv rm mkdir rmdir sync mount umount sleep kill ps date dd test"
# deze hebben een ingebouwde fallback in guard-lib.sh en zijn daarom alleen MELDING, geen
# weigering: timeout setsid usleep (g_run_timed/g_start_bg), cmp (g_files_equal -> md5-vergelijk)
FALLBACK="timeout setsid usleep cmp"

for a in $NEED; do
    if g_has_applet "$a"; then
        say "OK      $a"
    else
        say "MISSING $a  -> install refused (geen fallback voor dit applet)"
        RC=1
    fi
done
for a in $FALLBACK; do
    if g_has_applet "$a"; then
        say "OK      $a (fallback in guard-lib.sh zou niet nodig zijn)"
    else
        case "$a" in
            cmp) say "MISSING $a  -> OK: g_files_equal fallback = md5-vergelijk (P-1)" ;;
            *)   say "MISSING $a  -> OK: guard-lib.sh g_run_timed/g_start_bg fallback (sleep+kill / plain &)" ;;
        esac
    fi
done

# busybox versie melden (alleen lezen)
if g_has_applet busybox; then
    say "busybox: $(busybox 2>&1 | head -n 1)"
    say "applets: $(busybox --list 2>/dev/null | tr '\n' ' ')"
fi

# syntax-check van de guard-scripts (sh -n is read-only)
for s in "$G"/guard.sh "$G"/guard-lib.sh "$G"/guard-status.sh "$G"/guard-install.sh "$G"/guard-uninstall.sh "$G"/guard-preflight.sh "$G"/shim/gui-early.sh "$G"/modules/*/mod.sh; do
    [ -f "$s" ] || continue
    if sh -n "$s" 2>/dev/null; then
        say "SYNTAX OK  $s"
    else
        say "SYNTAX FAIL $s -> install refused"
        RC=1
    fi
done

if [ "$RC" = 0 ]; then
    say "ALLES OK - guard-v2 mag geinstalleerd worden"
else
    say "ONTBREKENDE APPLETS/SYNTAX - NIET installeren (zie boven)"
fi
exit $RC
