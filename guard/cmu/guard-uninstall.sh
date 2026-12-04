#!/bin/sh
# guard-uninstall.sh — terug naar de toestand VÓÓR de guard (besluit 2026-12-02: AA blijft
# op kit 3.1; de guard hangt aan de gui-early-regel, NIET aan aa-early.sh):
#   1. disarm all (state)
#   2. shim terugwisselen op het gui-early-pad: gui-early.sh.stock -> gui-early.sh
#      (één atomaire mv; tussenstand bestaat niet)
#   3. aa-early.sh (kit 3.1) wordt NOOIT aangeraakt
# `--purge` verwijdert daarna /data_persist/oemplus/guard/ (data-verwijder: vraag bevestiging)
# `--shadow-off`: ronde 1 = no-op (schaduwmodus is nooit uitgerold; besluit 2026-12-02).
# De rootfs wordt in geen van beide richtingen aangeraakt.
G=/data_persist/oemplus/guard
AA=/data_persist/dev/aa
GUI=/data_persist/dev/gui
PURGE=0; SHADOW_OFF=0
[ "$1" = "--purge" ] && PURGE=1
[ "$1" = "--shadow-off" ] && SHADOW_OFF=1

# 1. state disarm all (best-effort)
if [ -f "$G/guard-status.sh" ]; then
    G_ROOT=$G sh "$G/guard-status.sh" disarm all >/dev/null 2>&1
fi

# 1b. shadow-uit: ronde 1 (besluit 2026-12-02) = schadelose melding
if [ "$SHADOW_OFF" -eq 1 ]; then
    echo "shadow-uit: schaduwmodus is in ronde 1 verwijderd (besluit 2026-12-02); niets te doen"
fi

# 2. shim terug op het gui-early-pad (één mv; de stock-versie is bewaard als .stock)
if [ -f "$GUI/gui-early.sh.stock" ]; then
    mv "$GUI/gui-early.sh" "$GUI/gui-early.sh.guardv2" 2>/dev/null
    mv "$GUI/gui-early.sh.stock" "$GUI/gui-early.sh" 2>/dev/null && echo "gui-early.sh terug naar stock (guard-shim bewaard als gui-early.sh.guardv2)" || { echo "FOUT: stock terugzetten mislukt"; mv "$GUI/gui-early.sh.guardv2" "$GUI/gui-early.sh" 2>/dev/null; exit 1; }
    sync
else
    echo "geen gui-early.sh.stock gevonden — shim was nooit geactiveerd (niets te doen)"
fi

# 3. purge
if [ "$PURGE" = 1 ]; then
    echo "--purge: verwijder $G (bevat state + logs). Bevestig met 'ja':"
    read -r ans
    if [ "$ans" = ja ]; then
        rm -rf "$G" "$G.old" 2>/dev/null && sync && echo "$G verwijderd"
    else
        echo "purge overgeslagen"
    fi
fi
echo "Klaar. Volgende boot is exact de huidige opzet (AA-kit 3.1 + stock gui-early)."
