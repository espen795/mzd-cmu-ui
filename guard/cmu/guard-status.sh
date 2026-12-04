#!/bin/sh
# guard-status.sh - status | verify [mod|all] | arm <mod> [once|count N|auto] | disarm <mod|all> | rearm <mod> | log | boots
# Draait OP DE CMU via SSH (mag op een lopend systeem; uptime-toets NIET van toepassing hier).
# Ronde 1 fix (Fable top-5 #2): rearm-reden gaat door g_sanitize_waarde (geen spaties ->
# state-schrijf wordt niet meer geweigerd), mislukken geeft exit 1 (was: exit 0), en
# arm/disarm/rearm laden de state uit .bak als het hoofdbestand ongeldig is (rc 2).
# RONDE 2b (owner decision 2026-12-03): integriteit (MANIFEST/md5) ALLEEN hier (verify + arm),
# NOOIT in het boot-pad. `arm` weigert een module waarvan het MANIFEST faalt.
G=${G_ROOT:-/data_persist/oemplus/guard}
. "$G/guard-lib.sh"
g_load_conf
g_load_modules >/dev/null   # NIET in $( ): de MP_* cache moet in deze shell blijven

cmd=${1:-status}
mod=${2:-}
arg=${3:-}

# state laden: hoofd, anders .bak. rc 0 = ok (STATE_SRC=0 hoofd, 1 = uit .bak), rc 1 = ongeldig.
# Na laden uit .bak wordt het HOOFDBESTAND hersteld (anders faalt elke volgende
# g_commit_state, omdat die het ongeldige hoofd naar .bak zou kopieren).
STATE_SRC=0
load_state() {
    STATE_SRC=0
    if g_read_state "$G_STATEFILE"; then return 0; fi
    if g_read_state "$G_STATEBAK"; then
        STATE_SRC=1
        echo "state geladen uit .bak (hoofd ongeldig)" >&2
        g_write_state 2>/dev/null   # hoofd herstellen vanuit de geladen (geldige) .bak-state
        return 0
    fi
    return 1
}
# state schrijven: rc 0 ok; bij mislukken melding + exit 1 (nooit exit 0 bij fout)
save_state() {
    tmp=$G_STATE/guard.state.cmd
    if g_build_state "$tmp" && g_commit_state "$tmp"; then
        g_read_state "$G_STATEFILE"
        return 0
    fi
    # hoofd ongeldig? herstel uit .bak en probeer opnieuw (een keer)
    if ! g_read_state "$G_STATEFILE" 2>/dev/null && g_read_state "$G_STATEBAK" 2>/dev/null; then
        g_write_state 2>/dev/null
        if g_build_state "$tmp" && g_commit_state "$tmp"; then
            g_read_state "$G_STATEFILE"
            return 0
        fi
    fi
    echo "SCHRIJVEN MISLUKT" >&2
    return 1
}

# RONDE 2c: module met payload/overlay = tree-module (uib2): de volledige gui-kopie
# ($d/gui) moet paraat zijn; bij arm wordt die ter plekke aufgebaut (alleen hier, NOOIT boot).
is_tree_mod() { [ -d "$(g_mod_dir "$1")/payload/overlay" ]; }
ensure_tree() {  # $1=mod - als tree-module: kopie opbouwen als die ontbreekt/faalt; rc 0 = paraat
    d=$(g_mod_dir "$1")
    [ -n "$d" ] || return 1
    [ -d "$d/payload/overlay" ] || return 0   # geen tree-module -> niets te doen
    if g_check_uib2_tree "$d"; then echo "$1: gui-kopie al paraat"; return 0; fi
    echo "$1: gui-kopie (her)opbouwen uit $G_JCI/gui + overlay ..."
    # RONDE 2c: bij een gefaalde build de (incomplete) kopie opruimen - anders zou een
    # volgende check een halve boom als "paraats" kunnen zien.
    g_build_uib2_tree "$d" || { rm -rf "$d/gui" "$d/MANIFEST-GUI.md5" 2>/dev/null; return 1; }
    g_check_uib2_tree "$d" || { rm -rf "$d/gui" "$d/MANIFEST-GUI.md5" 2>/dev/null; return 1; }
}
# verify_mod <mod>: rc 0 = MANIFEST.md5 van de module klopt + (tree-module) gui-kopie paraat
verify_mod() {
    d=$(g_mod_dir "$1")
    [ -n "$d" ] || { echo "module '$1' bestaat niet"; return 1; }
    if g_check_manifest "$d"; then
        :
    else
        g_log "verify: $1 FAALT (MANIFEST.md5)"
        echo "$1: FAALT (MANIFEST.md5 wijkt af)"
        return 1
    fi
    if [ -d "$d/payload/overlay" ]; then
        if g_check_uib2_tree "$d"; then
            g_log "verify: $1 OK (MANIFEST.md5 + gui-kopie + MANIFEST-GUI.md5)"
            echo "$1: OK (MANIFEST.md5 + gui-kopie paraat, MANIFEST-GUI.md5 klopt)"
            return 0
        fi
        g_log "verify: $1 FAALT (gui-kopie ontbreekt/incompleet)"
        echo "$1: FAALT (gui-kopie ontbreekt of MANIFEST-GUI.md5 wijkt af - bouw opnieuw via arm)"
        return 1
    fi
    g_log "verify: $1 OK (MANIFEST.md5 klopt)"
    echo "$1: OK (MANIFEST.md5 klopt)"
    return 0
}

case "$cmd" in
verify)
    # RONDE 2b: expliciete integriteitscheck op verzoek (boot doet dit niet meer)
    [ -n "$mod" ] || mod=all
    RC=0
    if [ "$mod" = all ]; then
        for e in $MODS; do n=${e%%:*}; verify_mod "$n" || RC=1; done
    else
        verify_mod "$mod" || RC=1
    fi
    exit $RC
    ;;
status)
    echo "guard $G_VERSION"
    g_fw_ok && echo "firmware-sentinel: OK (v74)" || echo "firmware-sentinel: FOUT (geen v74?)"
    [ -e "$G_OFF" ] && echo "OFF (handmatig) aanwezig -> alles uit"
    if load_state; then
        [ "$STATE_SRC" = 1 ] && echo "state: geladen uit .bak (hoofd ongeldig)"
        echo "state seq=$ST_seq"
    else
        echo "state: ONGELDIG (hoofd + .bak) -> alle modules deze boot stock"
    fi
    for e in $MODS; do
        naam=${e%%:*}
        d=${e#*:}
        st=$(g_state_get "$naam" mode); st=${st:-off}
        fail=$(g_state_get "$naam" fail); short=$(g_state_get "$naam" short)
        healthy=$(g_state_get "$naam" healthy); soak=$(g_state_get "$naam" soak_s)
        why=$(g_state_get "$naam" why)
        fp=$(g_state_get "$naam" fp)
        run=""
        [ -e "$G_TMP/run/$naam" ] && run=" GEMOUNT deze boot"
        echo "  $naam: mode=$st fail=${fail:-0} short=${short:-0} healthy=${healthy:-0} soak_s=${soak:-0}${run}"
        [ -n "$why" ] && echo "    reden: $why"
        [ -n "$fp" ] && echo "    fingerprint: $fp"
        case "$st" in
            off-auto|off-usb|off-user)
                echo "    herstel: sh $G/guard-status.sh rearm $naam" ;;
        esac
    done
    echo "log: $G_LOG   boots: $G_BOOTS"
    ;;
arm)
    [ -n "$mod" ] || { echo "gebruik: arm <mod> [once|count N|auto]"; exit 1; }
    d=$(g_mod_dir "$mod")
    [ -n "$d" ] || { echo "module '$mod' bestaat niet"; exit 1; }
    # RONDE 2b: integriteit voor het wapenen (enige boot-onafhankelijke moment naast install)
    if ! g_check_manifest "$d"; then
        g_log "arm geweigerd: $mod MANIFEST.md5 faalt"
        echo "arm geweigerd: $mod MANIFEST.md5 faalt (herstel het bestand, bv. via herinstallatie)"; exit 1
    fi
    # RONDE 2c (BLOCKER uib2-payload): tree-module -> volledige gui-kopie opbouwen/controleren
    # VOOR het wapenen (alleen hier + install; NOOIT tijdens boot). Bij falen: arm geweigerd,
    # state onaangeroerd (mode blijft off).
    if ! ensure_tree "$mod"; then
        g_log "arm geweigerd: $mod gui-kopie niet paraat"
        echo "arm geweigerd: $mod gui-kopie kon niet aufgebaut/gecontroleerd worden"; exit 1
    fi
    load_state || { echo "state ongeldig -> herstellen niet mogelijk via arm"; exit 1; }
    case "$arg" in
        ''|auto) g_state_set "$mod" mode trial ;;
        once) g_state_set "$mod" mode once ;;
        count) n=$3; g_isnum "$n" && [ "$n" -ge 1 ] && [ "$n" -le 20 ] || { echo "count N (1..20)"; exit 1; }
               g_state_set "$mod" mode count; g_state_set "$mod" count_n "$n" ;;
        *) echo "onbekend: $arg (once|count N|auto)"; exit 1 ;;
    esac
    g_state_set "$mod" fail 0; g_state_set "$mod" short 0; g_state_set "$mod" healthy 0; g_state_set "$mod" soak_s 0
    save_state && echo "$mod gewapend: ${arg:-auto} (trial)" || exit 1
    ;;
disarm)
    [ -n "$mod" ] || { echo "gebruik: disarm <mod|all>"; exit 1; }
    load_state || { echo "state ongeldig"; exit 1; }
    if [ "$mod" = all ]; then
        for e in $MODS; do
            n=${e%%:*}
            g_state_set "$n" mode off-user
        done
    else
        g_state_set "$mod" mode off-user
    fi
    save_state && echo "uitgezet: $mod" || exit 1
    ;;
rearm)
    # off-auto / off-usb / off-user -> trial met teller-reset (SSH-herstel).
    # Top-5 #2 fix: reden door g_sanitize_waarde (anders weigert g_commit_state het bestand)
    [ -n "$mod" ] || { echo "gebruik: rearm <mod>"; exit 1; }
    load_state || { echo "state ongeldig"; exit 1; }
    g_state_set "$mod" mode trial
    g_state_set "$mod" fail 0; g_state_set "$mod" short 0; g_state_set "$mod" healthy 0; g_state_set "$mod" soak_s 0
    g_state_set "$mod" why "$(g_sanitize_waarde "rearm-via-ssh")"
    save_state && echo "$mod gerearmd -> trial" || exit 1
    ;;
log)
    tail -n "${arg:-50}" "$G_LOG" 2>/dev/null
    ;;
boots)
    tail -n "${arg:-20}" "$G_BOOTS" 2>/dev/null
    ;;
*)
    echo "gebruik: guard-status.sh {status|verify [mod|all]|arm <mod> [once|count N|auto]|disarm <mod|all>|rearm <mod>|log [n]|boots [n]}"
    exit 1
    ;;
esac
