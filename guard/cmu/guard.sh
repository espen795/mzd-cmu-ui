#!/bin/sh
# guard.sh - modulaire boot-guard v2 (CMU v74, busybox 1.19 ash). Kern.
# Boot-fase (voorgrond in de hook via de shim) + watch-fase (losgekoppeld).
#
# RONDE 1 (owner decision 2026-12-02, Fable stap 1 + top-5): KERN vereenvoudigd/versneld.
#  - EEN strikt pad per module: teller (durable, teruggelezen) -> mount -> verify.
#    mount-grens: uptime <= mount_deadline_s (UI: 20 s, Fable S.1 punt 4).
#  - WEG: class opera/hooked, asynchrone teller (bump &), vroege stick-probe L1,
#    schaduwmodus, de twee vaste `sleep 1`.
#  - Blijft: L2 (stick in systeem-mounts, watch) + L3 (een herstart) + ON-stick.
#  - Faalt ALTIJD open: elke twijfel = module niet mounten = fabriek. Geen set -e.
# RONDE 2b (owner decision 2026-12-03, leidend): de boot-fase doet ALLEEN wat per boot nodig is:
#  a. firmware-sentinel = v74 (een bestand lezen; bij afwijking niets doen),
#  b. USB-vlag/stick-check (OFF/ON),
#  c. crash-detectie: teller durable ophogen voor mount, oordeel later in de watch
#     (gezond = Opera leeft), MAXFAIL -> off-auto,
#  d. mount + controleren dat de mount in /proc/mounts staat.
#  Integriteit (MANIFEST/md5 van module-bestanden) ALLEEN bij install/arm (guard-install.sh,
#  guard-status.sh arm|verify), NIET bij elke boot. g_check_manifest zit dus NIET in het
#  boot-pad (was r.~255); een kapot bestand vangt de crash-teller.
# Zie the boot-guard v2 design doc (besluit onderaan) en
# the rollout review doc (Stap 1, Top-5).

# padvariabelen komen uit guard-lib.sh (harnas overschrijft G_* voor sourcen in tests)
. "${G_LIB:-/data_persist/oemplus/guard/guard-lib.sh}"

MODE=${1:-boot}

g_load_conf
mkdir -p "$G_STATE" "$G_LOGDIR" "$G_RUN_DIR" "$G_KILLDIR" 2>/dev/null
g_rotate_log

WDOG=
start_watchdog() {
    # harnas: G_NO_WDOG=1 schakelt de watchdog-subshell UIT (voorkomt achtergrondproces in de sandbox)
    [ -n "${G_NO_WDOG:-}" ] && { WDOG=; return 0; }
    ( sleep "$G_CONF_WATCHDOG_S"; kill -9 $$ 2>/dev/null ) </dev/null >/dev/null 2>&1 &
    WDOG=$!
}
kill_watchdog() { [ -n "$WDOG" ] && kill "$WDOG" 2>/dev/null; WDOG=; }
done_() {  # fail-open eindpunt boot-fase
    g_log "klaar: $*"
    [ -n "${BOOTLINE:-}" ] && g_boots_line "$BOOTLINE $*"
    kill_watchdog
    exit 0
}

# run_mod <naam> <fase> [arg] - module in subproces met tijdslimiet (seconden uit module.conf).
# rc: 0 ok, 1 nee (schoon), 2 fout+niet teruggedraaid (STRIKT geteld), 3 geen oordeel.
# Budget in HELE seconden (Fable top-5 #4: geen deling naar 1 s; de module heeft eigen
# grenzen en de watchdog van 12 s is de harde grens). Fallback doodt het kind echt.
run_mod() {
    m=$1; fase=$2; arg=${3:-}
    g_san_g "$m"; _san=$G_SAN
    eval "dir=\${MP_${_san}_dir:-}"
    [ -n "$dir" ] || return 1
    eval "budget_s=\${MP_${_san}_check_budget_ms:-}"
    case "$fase" in mount|verify) eval "budget_s=\${MP_${_san}_mount_budget_ms:-}" ;; esac
    g_isnum "$budget_s" || budget_s=1500
    mb=$((budget_s / 1000)); [ "$mb" -lt 1 ] && mb=1
    [ "$mb" -gt 12 ] && mb=12
    # uitrol 03-12: in de watch (geniced, niet tijdkritisch) nooit krapper dan 15 s - health/
    # fingerprint liepen tijdens de Opera-start tegen de 1 s-grens aan (rc 2 -> strikt tellen).
    [ "$MODE" = watch ] && [ "$mb" -lt 15 ] && mb=15
    # mod.sh krijgt ALLE padvariabelen mee via env; T0 = boot-start in s
    AA_M="$dir"; export AA_M
    TMPAA=${G_TMPAA:-/tmp/oemplus/aa}; export TMPAA
    T_U="$G_JCI/usbmgr/svcjciusbmgr.so"; export T_U
    T_A="$G_JCI/aapa/blmjciaapa.so"; export T_A
    MOUNTS="$G_MOUNTS"; export MOUNTS
    MEMINFO="$G_MEMINFO"; export MEMINFO
    PROC="$G_PROC"; export PROC
    RUN="$G_RUN"; export RUN
    UPTIME="$G_PROC/uptime"; export UPTIME
    G_LOG="$G_LOG"; export G_LOG
    G_JCI="$G_JCI"; export G_JCI
    MODNAME="$m"; export MODNAME   # mod.sh logt met de module-naam (was hardcoded [aa-mod])
    G_STATEFILE="$G_STATEFILE"; export G_STATEFILE
    g_upd; T0="${T0_S:-$G_UP}"; export T0
    g_run_timed "$mb" $G_SH "$dir/mod.sh" "$fase" $arg 2>/dev/null
    rc=$?
    if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ] || [ "$rc" -eq 143 ]; then
        # timeout: als een claim er staat -> rc 2 (actief), anders 1
        g_san_g "$m"; eval "cl=\${MP_${G_SAN}_claims:-}"
        if [ -n "$cl" ]; then
            g_split_claims "$cl"
            for cc in $G_CLAIMS; do
                mount_bezet "$cc" && { g_log "[$m] $fase timeout na ${mb}s, $cc staat -> rc=2"; return 2; }
            done
        fi
        g_log "[$m] $fase timeout na ${mb}s -> rc=1"
        return 1
    fi
    return $rc
}

# hit_module <mod> <hits> -> rc 0 = getroffen (usbkey of 'all')
hit_module() {
    m=$1; hits=$2
    case " $hits " in *" all "*) return 0 ;; esac
    g_san_g "$m"; eval "uk=\${MP_${G_SAN}_usbkey:-}"
    [ -n "$uk" ] || uk=$m
    g_lower_g "$uk"; uk=$G_LOWER
    case " $hits " in *" $uk "*) return 0 ;; esac
    return 1
}
# usb_off <mod> <laag>: mode=off-usb + reden (persistent). rc 0 = geschreven.
# RONDE 2 fix (M2): alleen voor modules met een run-marker of een gewapende modus
# (trial|proven|count|once) - een module die off/off-auto/off-user was, krijgt GEEN
# off-usb (een stick zet nooit iets aan dat the owner uit had; de vorige modus staat in why).
usb_off() {
    m=$1
    g_san_g "$m"; _san=$G_SAN
    if ! g_is_run "$m"; then
        eval "_st=\${ST_mod_${_san}_mode:-}"
        case "$_st" in
            trial|proven|count|once) ;;   # gewapend -> off-usb OK
            *) g_log "[$m] usb_off geweigerd: mode=$_st niet gewapend (M2: stick zet niets aan)"; return 1 ;;
        esac
    fi
    g_state_set "$m" mode off-usb
    g_upd_cs
    g_sanitize_waarde_g "stick-${2:-l2}-$G_UPCS"; _why=$SV
    # bewaar de vorige modus in why (M2): ON zet alleen terug als why met stick- begint
    eval "_pm=\${ST_mod_${_san}_mode:-}"
    g_state_set "$m" why "$_why"
    g_write_state && { g_log "[$m] off-usb geschreven (was: $_pm)"; return 0; }
    g_log "[$m] off-usb SCHRIJVEN MISLUKT (alleen log)"
    return 1
}

# ---- BOOT-FASE ---------------------------------------------------------------------------------
if [ "$MODE" = boot ]; then
    # Uitrol 03-12: EERST wachten tot de AA-kit (aa-early.sh) klaar is. De guard draaide tegelijk
    # met de kit in het venster 11-18 s; op de CMU kostte dat de kit zijn aapa-tijdsgrens (7 s).
    # De kit start de shim al voor zijn eigen werk (aa-early r.65), dus zonder wachten botsen ze.
    # Voor start_watchdog: de wachttijd valt niet onder het 12 s-budget van de boot-fase.
    g_wait_kit
    start_watchdog
    g_upd_cs; g_upd
    T0=$G_UPCS
    T0_S=${G_UP:-0}
    # t0 als "s.cs" zonder awk-pipe: G_UPCS is al "SScc"
    BOOTLINE="seq= t0=${G_UP}.${G_UPCS#${G_UP}}"
    g_log "==== boot ==== guard $G_VERSION (kit: $G_KITWAIT)"

    # o@m W1 (2026-12-04): vlag (tranlogoend.pid) al aanwezig bij t0 < 15 s kan alleen als
    # /var/run persistent is (verse boot: TranLogoEnd-speler start pas ~26 s, p0-meting S.C1).
    # Dan wordt de vlag deze boot genegeerd (g_mount_gate -> fall back op mount_gate_max_s).
    # Drempel 15 s: ruim boven normale guard-t0 (10-12 s), ver onder de vlag (~26 s).
    # Live beforehand read-only: mount | grep -E ' /var/run| /tmp '; ls -la /var/run
    G_GATE_STALE=0
    if [ -e "$G_RUN/tranlogoend.pid" ] && [ "$T0_S" -lt 15 ]; then
        G_GATE_STALE=1
        g_log "gate: vlag al aanwezig bij start (persistent /var/run?) @${T0_S}s - genegeerd deze boot (W1)"
    fi

    # fase 0: globaal, alleen lezen
    g_upd; up=$G_UP
    [ "$up" -le 120 ] || done_ "uptime ${up}s > 120: niet vanuit de hook"
    [ ! -e "$G_OFF" ] || done_ "OFF (handmatig) aanwezig"
    g_fw_ok1 || done_ "firmware-sentinel faalt (geen v74)"
    # lock (1 watch-fase per boot)
    read -r _wpid < "$G_TMP/pid" 2>/dev/null
    if [ -z "${G_HARNESS:-}" ] && [ -f "$G_TMP/pid" ] && kill -0 "$_wpid" 2>/dev/null; then
        done_ "watch-fase draait al (pid $_wpid)"
    fi
    echo $$ > "$G_TMP/pid" 2>/dev/null
    if g_read_state "$G_STATEFILE"; then src=0
    elif g_read_state "$G_STATEBAK"; then src=2
    else done_ "state ongeldig (hoofd + .bak)"; fi
    [ "$src" = 2 ] && g_log "state uit .bak geladen (hoofd ongeldig)"

    # modules een keer parsen (cache). LET OP: GEEN command-substitutie - de MP_* cache
    # wordt in een subshell gezet en zou verdwijnen; g_load_modules zet MODS globaal.
    g_load_modules >/dev/null
    [ -n "$MODS" ] || done_ "geen geldige modules"

    # plan: per module wanted? (mode off/off-* = skip)
    # RONDE 2b: exclusie uib2 <-> uiterm - als uib2 gemount wordt, mount uiterm NOOIT deze boot
    # (beide claimen (een deel van) /jci/gui; de kopie van uib2 bevat de Terminal-patch al).
    # Als uib2 UIT is of uitvalt, mount uiterm zelfstandig. Een fout in de een zet de ander
    # nooit uit (aparte tellers/state per module).
    WANTED=
    for e in $MODS; do
        naam=${e%%:*}
        g_san_g "$naam"; eval "st=\${ST_mod_${G_SAN}_mode:-}"
        case "$st" in
            off|off-auto|off-usb|off-user|'') g_log "plan $naam: SKIP (mode=${st:-off})" ;;
            *) WANTED="$WANTED $naam"; g_log "plan $naam: mode=${st:-off}" ;;
        esac
    done
    # RONDE 2b exclusie uib2 <-> uiterm, DYNAMISCH op claims (niet op namen): twee gewapende
    # modules wier claims overlappen (de een is een prefix van de ander, bv. /jci/gui vs
    # /jci/gui/apps/system/js/systemApp.js) hebben een eigenaar per boot: de module met de
    # KORTSTE claim (grootste boom, dekt de ander) wint. De verliezer blijft wanted maar
    # wordt in de mount-fase overgeslagen ZOLANG de winnaar ook mount; valt de winnaar uit
    # (niet gemount), mount de verliezer zelfstandig (fallback). Een fout/off-auto van de een
    # verandert de state van de ander nooit (aparte tellers/state per module).
    # EXCL_WIN: spatie-gescheiden "verliezer:winnaar"-paren.
    EXCL_WIN=
    for w in $WANTED; do
        g_san_g "$w"; eval "cl=\${MP_${G_SAN}_claims:-}"
        [ -n "$cl" ] || continue
        for w2 in $WANTED; do
            [ "$w2" = "$w" ] && continue
            g_san_g "$w2"; eval "cl2=\${MP_${G_SAN}_claims:-}"
            [ -n "$cl2" ] || continue
            g_split_claims "$cl"; _cl1=$G_CLAIMS; g_split_claims "$cl2"
            for c in $_cl1; do
                for c2 in $G_CLAIMS; do
                    case "$c2" in "$c"/*)
                        case " $EXCL_WIN " in *" $w2:$w "*) ;; *)
                            EXCL_WIN="$EXCL_WIN $w2:$w"
                            g_log "exclusie plan: claim $c van $w dekt $c2 van $w2 -> $w wint deze boot" ;; esac
                    ;; esac
                done
            done
        done
    done
    # mount-volgorde: kortste claim eerst (breedste boom eerst), zodat de winnaar van een
    # claim-conflict voor de verliezer mount (anders bezet de verliezer het pad eerst).
    # Insertie-sort op claim-lengte, 0 forks.
    if [ -n "$EXCL_WIN" ]; then
        _sorted=
        for w in $WANTED; do
            g_san_g "$w"; eval "_cl=\${MP_${G_SAN}_claims:-}"
            _len=${#_cl}
            _ins=0; _new=
            for _e in $_sorted; do
                _el=${_e%%|*}; _en=${_e#*|}
                if [ "$_len" -lt "$_el" ] && [ "$_ins" = 0 ]; then _new="$_new$_len|$w
"; _ins=1; fi
                _new="$_new$_e
"
            done
            [ "$_ins" = 0 ] && _new="$_new$_len|$w
"
            _sorted=$_new
        done
        WANTED=
        for _e in $_sorted; do _en=${_e#*|}; WANTED="$WANTED $_en"; done
        g_log "mount-volgorde (kortste claim eerst):$WANTED"
    fi
    # L2/ON: ook zonder gewapende module de watch starten als er een module op off-usb
    # staat (Fable top-5 #3a): een -ON-stick moet dan gezien kunnen worden.
    WATCH_ONLY=
    [ -n "$WANTED" ] || {
        for e in $MODS; do
            naam=${e%%:*}
            g_san_g "$naam"; eval "_st=\${ST_mod_${G_SAN}_mode:-}"
            if [ "$_st" = off-usb ]; then WANTED="$naam"; WATCH_ONLY=1; g_log "plan $naam: watch-only (off-usb, ON-stick check)"; break; fi
        done
    }
    [ -n "$WANTED" ] || done_ "geen module gewapend"
    # watch-only: geen mount-pad, alleen de watch-fase starten (anders raakt de teller/mount-grens)
    if [ -n "$WATCH_ONLY" ]; then
        g_log "watch-only boot: geen mount-pad voor $WANTED"
        g_upd_cs
        BOOTLINE="$BOOTLINE $WANTED=watch-only fw=ok t_end=$G_UPCS"
        g_boots_line "$BOOTLINE"
        [ -n "${G_HARNESS:-}" ] || g_start_bg_nice $G_SH "$G_ROOT/guard.sh" watch
        kill_watchdog
        exit 0
    fi

    # B1: maxfail/maxshort-controle VOOR de mount (boot-fase; state is hier geladen)
    boot_maxfail_check() {   # $1=mod -> rc 0 = ok (mount mag), 1 = skip (off-auto geschreven)
        m=$1
        g_state_getg "$m" mode; st=$SG
        case "$st" in
            trial)
                g_san_g "$m"; _san=$G_SAN; eval "mf=\${MP_${_san}_maxfail:-}"; g_isnum "$mf" || mf=3
                eval "f=\${ST_mod_${_san}_fail:-}"; g_isnum "$f" || f=0
                if [ "$f" -ge "$mf" ]; then
                    g_state_set "$m" mode off-auto
                    g_sanitize_waarde_g "fail${f}-ge-maxfail${mf}-boot"; g_state_set "$m" why "$SV"
                    g_log "[$m] fail $f >= maxfail $mf (boot-fase) -> off-auto, niet gemount"
                    BOOTLINE="$BOOTLINE $m=off-auto-boot"
                    g_write_state
                    return 1
                fi ;;
            proven)
                g_san_g "$m"; _san=$G_SAN
                eval "ms=\${MP_${_san}_maxshort:-}"; g_isnum "$ms" || ms=20
                eval "s=\${ST_mod_${_san}_short:-}"; g_isnum "$s" || s=0
                if [ "$s" -ge "$ms" ]; then
                    g_state_set "$m" mode trial
                    g_state_set "$m" fail 1
                    g_state_set "$m" healthy 0
                    g_state_set "$m" soak_s 0
                    g_log "[$m] short $s >= maxshort $ms (boot-fase) -> proven ingetrokken, trial fail=1"
                    BOOTLINE="$BOOTLINE $m=short-max-boot"
                    g_write_state
                fi ;;
        esac
        return 0
    }

    # ---- fase 1: per module EEN strikt pad: teller -> mount -> verify -----------------------
    # mount-grens: uptime <= mount_deadline_s (Fable: UI 20 s; Opera wacht niet, F7).
    # RONDE 2b (proccount): de teller-write is GEBATCHT - alle gewapende modules krijgen hun
    # teller in memory (fail+1 / short+1 / once->off / count--) en er gaat EEN g_write_state
    # heen voor de eerste mount (B1: durable + teruggelezen voor mount). Een module die
    # uiteindelijk niet mount, krijgt de teller in memory terug; de eind-write persist.
    BUMP_OK=0
    for m in $WANTED; do
        g_san_g "$m"; _san=$G_SAN; eval "dir=\${MP_${_san}_dir:-}"
        [ -n "$dir" ] || continue
        g_is_run "$m" && { g_log "[$m] al gemount deze boot"; continue; }
        eval "st=\${ST_mod_${_san}_mode:-}"
        g_upd
        g_log "[$m] pad start (mode=$st up=$G_UP s)"
        case "$st" in
            once)   g_state_set "$m" mode off ;;                                   # once UIT voor de mount (top-5 #5c)
            count)  eval "n=\${ST_mod_${_san}_count_n:-}"; g_isnum "$n" || n=1
                    if [ "$n" -gt 1 ]; then g_state_set "$m" count_n $((n - 1))
                    else g_state_set "$m" mode off; fi ;;
            trial)  eval "f=\${ST_mod_${_san}_fail:-}"; g_isnum "$f" || f=0
                    g_state_set "$m" fail $((f + 1)) ;;
            proven) eval "s=\${ST_mod_${_san}_short:-}"; g_isnum "$s" || s=0
                    g_state_set "$m" short $((s + 1)) ;;
        esac
    done
    # B1: een durable schrijfactie voor ALLE tellers, voor de eerste mount
    if g_write_state; then
        g_log "teller geschreven+teruggelezen (alle modules)"
        g_log "teller geschreven"   # expliciete markerregel (tests asserten hierop)
        BUMP_OK=1
    else
        g_log "state niet aantoonbaar geschreven -> ALLE modules blocked (B1), NIET gemount"
        for m in $WANTED; do BOOTLINE="$BOOTLINE $m=bumpfail"; done
    fi

    G_GATE_STALE=${G_GATE_STALE:-0}
    for m in $WANTED; do
        g_san_g "$m"; _san=$G_SAN; eval "dir=\${MP_${_san}_dir:-}"
        [ -n "$dir" ] || continue
        g_is_run "$m" && continue
        eval "st=\${ST_mod_${_san}_mode:-}"
        # B1: zonder succesvolle gebatchte teller-write mount NIHAND (fail-open)
        [ "$BUMP_OK" = 1 ] || { g_log "[$m] bump fail -> blocked, NIET gemount"; continue; }
        # B1-doorcheck na de teller: fail>=maxfail (nu na de bump) -> off-auto, NIET mounten
        boot_maxfail_check "$m" || { g_log "[$m] maxfail na teller -> off-auto, niet gemount"; continue; }

        # RONDE 2b exclusie: deze module is verliezer van een claim-conflict EN de winnaar
        # is deze boot WEL gemount -> overslaan (een eigenaar van het claim-pad per boot).
        skip=
        for pair in $EXCL_WIN; do
            loser=${pair%%:*}; winner=${pair#*:}
            [ "$loser" = "$m" ] || continue
            if g_is_run "$winner"; then
                skip=1; g_log "[$m] exclusie: $winner gemount -> $m overgeslagen (claim-conflict, een eigenaar)"
            fi
        done
        if [ "$skip" = 1 ]; then
            # RONDE 2 fix (M1): exclusie-skip zet de teller TERUG (niet gemount = niet
            # geteld, kit m3) - anders loopt fail op bij elke gezonde boot van de winnaar
            # en staat de verliezer na 3 boots ten onrechte op off-auto (fallback weg).
            case "$st" in
                trial)  g_state_getg "$m" fail; f=$SG; g_isnum "$f" && [ "$f" -gt 0 ] && g_state_set "$m" fail $((f - 1)) ;;
                proven) g_state_getg "$m" short; s=$SG; g_isnum "$s" && [ "$s" -gt 0 ] && g_state_set "$m" short $((s - 1)) ;;
            esac
            continue
        fi

        # (b) mount-grens: ZONDER mount_gate alleen de oude mount_deadline_s.
        # mount_gate=intro (Fable S.B3, o@m W2 2026-12-04): de gate-toets staat DIRECT voor
        # de mount (niet hier), omdat check+mount ~8 s kosten en anders systemApp.js al geladen
        # kan zijn. Hier alleen het fallback-pad voor modules zonder gate.
        eval "gate=\${MP_${_san}_mount_gate:-}"
        if [ "$gate" = intro ]; then
            : # gate-toets gebeurt direct voor run_mod mount (hieronder)
        else
        eval "dl=\${MP_${_san}_mount_deadline_s:-}"; g_isnum "$dl" || dl=20
        g_upd; up=$G_UP
        if [ "$up" -gt "$dl" ]; then
            g_log "[$m] uptime ${up}s > mount_deadline_s ${dl}s -> blocked (mount-grens)"
            BOOTLINE="$BOOTLINE $m=deadline"
            # teller terug (module mount deze boot niet; kit m3) - in memory; eind-write dekt het
            case "$st" in
                trial)  g_state_getg "$m" fail; f=$SG; g_isnum "$f" && [ "$f" -gt 0 ] && g_state_set "$m" fail $((f - 1)) ;;
                proven) g_state_getg "$m" short; s=$SG; g_isnum "$s" && [ "$s" -gt 0 ] && g_state_set "$m" short $((s - 1)) ;;
            esac
            continue
        fi
        fi

        # (c) check + claim-bezet + mount + verify
        # RONDE 2b (owner decision 2026-12-03): GEEN manifest/md5 per boot. Integriteit checkt
        # alleen guard-install.sh / guard-status.sh arm|verify. Een kapot module-bestand wordt
        # door de crash-teller (teller voor mount + oordeel in de watch) gevangen.
        run_mod "$m" check || { g_log "[$m] check faalt -> blocked"; BOOTLINE="$BOOTLINE $m=checkfail"
            # RONDE 2 fix (M1): checkfail zet de teller TERUG (niet gemount = niet geteld)
            case "$st" in
                trial)  g_state_getg "$m" fail; f=$SG; g_isnum "$f" && [ "$f" -gt 0 ] && g_state_set "$m" fail $((f - 1)) ;;
                proven) g_state_getg "$m" short; s=$SG; g_isnum "$s" && [ "$s" -gt 0 ] && g_state_set "$m" short $((s - 1)) ;;
            esac
            continue; }
        eval "cl=\${MP_${G_SAN}_claims:-}"
        if [ -n "$cl" ]; then
            bezet=
            g_split_claims "$cl"
            for c in $G_CLAIMS; do
                mount_bezet "$c" && bezet=1
            done
            if [ -n "$bezet" ]; then g_log "[$m] claim $cl is al een mountpoint -> blocked"; BOOTLINE="$BOOTLINE $m=claimbezet"
                # RONDE 2 fix (M1): claimbezet zet de teller TERUG (niet gemount = niet geteld)
                case "$st" in
                    trial)  g_state_getg "$m" fail; f=$SG; g_isnum "$f" && [ "$f" -gt 0 ] && g_state_set "$m" fail $((f - 1)) ;;
                    proven) g_state_getg "$m" short; s=$SG; g_isnum "$s" && [ "$s" -gt 0 ] && g_state_set "$m" short $((s - 1)) ;;
                esac
                continue; fi
        fi
        # o@m W2 (2026-12-04): gate-toets direct voor de mount-aanroep (na run_mod check
        # en claim-bezet), niet eerder - check+mount kosten samen ~8 s en anders kan
        # systemApp.js al geladen zijn. Voor ALLE modules met mount_gate=intro (splash,
        # splashloop, uib2, uiterm): de start van de speler (splashloop) staat dus even
        # later in de boot dan de mount van de andere modules, maar nog steeds voor de
        # intro (~26 s) - splashloop houdt zijn eigen loop_start_max_s=20 als harde grens.
        if [ "$gate" = intro ]; then
            g_mount_gate "$m" || {
                g_log "[$m] mount_gate=intro geweigerd ($G_GATE_WHY) -> blocked, GEEN fail++"
                BOOTLINE="$BOOTLINE $m=gate"
                case "$st" in
                    trial)  g_state_getg "$m" fail; f=$SG; g_isnum "$f" && [ "$f" -gt 0 ] && g_state_set "$m" fail $((f - 1)) ;;
                    proven) g_state_getg "$m" short; s=$SG; g_isnum "$s" && [ "$s" -gt 0 ] && g_state_set "$m" short $((s - 1)) ;;
                esac
                continue
            }
        fi
        run_mod "$m" mount
        mrc=$?
        if [ "$mrc" -eq 0 ]; then
            run_mod "$m" verify
            vrc=$?
            [ "$vrc" -eq 0 ] || mrc=$vrc
        fi
        case $mrc in
            0|2)
                # fp zonder command-substitutie (1 subshell-fork bespaard): mod.sh fingerprint
                # schrijft naar stdout; redirect naar bestand + read = 0 extra forks
                run_mod "$m" fingerprint > "$G_TMP/fp.$$" 2>/dev/null
                read -r fp < "$G_TMP/fp.$$" 2>/dev/null
                g_mark_run "$m" "$fp"
                if [ "$mrc" = 0 ]; then g_upd_cs; g_log "[$m] mount OK @$G_UPCS fp=$fp"; BOOTLINE="$BOOTLINE $m=mount@$G_UPCS"
                else g_log "[$m] mount/verify rc=2 (actief, niet teruggedraaid) -> strikt geteld"; BOOTLINE="$BOOTLINE $m=rc2"; fi ;;
            *) g_log "[$m] mount/verify rc=$mrc -> niet gemount"; BOOTLINE="$BOOTLINE $m=blocked" ;;
        esac
        # rc!=0 (en !=2): teller terug (niet gemount; kit m3) - in memory
        if [ "$mrc" != 0 ] && [ "$mrc" != 2 ]; then
            case "$st" in
                trial)  g_state_getg "$m" fail; f=$SG; g_isnum "$f" && [ "$f" -gt 0 ] && g_state_set "$m" fail $((f - 1)) ;;
                proven) g_state_getg "$m" short; s=$SG; g_isnum "$s" && [ "$s" -gt 0 ] && g_state_set "$m" short $((s - 1)) ;;
            esac
        fi
    done
    # eind-schrijf: tellers terug voor modules die niet gemount zijn + eventuele off-auto
    g_write_state

    # ---- fase 2: afronden ---------------------------------------------------------------------
    g_upd_cs
    BOOTLINE="$BOOTLINE fw=ok t_end=$G_UPCS"
    g_boots_line "$BOOTLINE"
    g_log "boot-fase klaar @$G_UPCS: $BOOTLINE"

    # harnas: geen achtergrond-watch starten (run-bb119-tests.sh/inner.sh draait watch expliciet)
    [ -n "${G_HARNESS:-}" ] || g_start_bg_nice $G_SH "$G_ROOT/guard.sh" watch   # uitrol 03-12: G_LIB is op de CMU leeg -> pad was /guard.sh -> watch startte nooit
    kill_watchdog
    exit 0
fi

# ---- watch-helpers -----------------------------------------------------------------------------
list_mounted() { for f in "$G_RUN_DIR"/*; do [ -e "$f" ] && echo "${f##*/}"; done 2>/dev/null; }
list_all_mods() { for e in ${MODS:-}; do echo "${e%%:*}"; done; }
rearm_to_trial() {
    m=$1
    g_state_set "$m" mode trial
    g_state_set "$m" fail 0
    g_state_set "$m" healthy 0
    g_state_set "$m" soak_s 0
    g_write_state
}
verdict_healthy() {
    m=$1; dir=$2; t=$3
    run_mod "$m" fingerprint > "$G_TMP/fp.$$" 2>/dev/null; read -r fp < "$G_TMP/fp.$$" 2>/dev/null
    # 2026-12-04: run-fp en state-fp moeten in HETZELFDE formaat vergeleken worden.
    # g_mark_run/g_state_set sanitizen beide (max 64 tekens), maar de ruwe run-fp hier nog
    # niet - sanitizeeer hem hier zodat de vergelijking met de state-fp klopt (anders matcht
    # een 72-tekens fp nooit en raakt een module nooit proven).
    g_sanitize_waarde_g "$fp"; fp=$SV
    g_san_g "$m"; _san=$G_SAN
    eval "cur=\${ST_mod_${_san}_fp:-}"
    eval "st=\${ST_mod_${_san}_mode:-}"
    eval "h=\${ST_mod_${_san}_healthy:-}"; g_isnum "$h" || h=0
    if [ -z "$fp" ]; then g_log "[$m] fingerprint leeg -> strikt tellen"; fp=x; fi
    if [ "$fp" = "$cur" ] && [ -n "$cur" ]; then
        g_state_set "$m" healthy $((h + 1))
        g_state_set "$m" fail 0
        g_state_set "$m" short 0
        eval "pn=\${MP_${_san}_proven_n:-}"; g_isnum "$pn" || pn=0
        eval "ps=\${MP_${_san}_proven_soak_s:-}"; g_isnum "$ps" || ps=0
        eval "soak=\${ST_mod_${_san}_soak_s:-}"; g_isnum "$soak" || soak=0
        eval "late=\${ST_mod_${_san}_late:-}"; g_isnum "$late" || late=0
        if [ "$st" = trial ] && [ "$pn" -gt 0 ] && [ $((h + 1)) -ge "$pn" ] && [ "$soak" -ge "$ps" ] && [ "$late" = 0 ]; then
            g_state_set "$m" mode proven
            g_log "[$m] PROVEN @${t}s (healthy $((h+1))>=$pn, soak $soak>=$ps, late 0)"
        fi
        g_write_state && g_log "[$m] gezond @${t}s (healthy $((h+1)))" || g_log "[$m] gezond maar state-schrijf mislukt"
        g_boots_line "verdict=$m:ok@$t"
    else
        # B3: fp wisselt -> vastleggen op de werkelijke set; proven -> trial
        # 2026-12-04 (state-verlies, 32-state-verlies.txt): fp wordt via g_state_set
        # gesanitizerd weggeschreven (guard-lib.sh) - een fp met verboden tekens kan zo NOOIT
        # een ongeldige state maken. Log wel als de fp afdwaalt van het geldige formaat.
        case "$fp" in *[!a-z0-9._+:-]*|"") g_log "[$m] fp ongeldig formaat -> gesanitizerd weggeschreven (run=[$fp])" ;; esac
        g_state_set "$m" fp "$fp"
        g_state_set "$m" healthy 1
        g_state_set "$m" fail 0
        g_state_set "$m" short 0
        g_state_set "$m" soak_s 0
        if [ "$st" = proven ]; then
            g_state_set "$m" mode trial
            g_log "[$m] fp gewisseld (run=[$fp] was=[$cur]) -> proven terug naar trial, fp vastgelegd"
        else
            g_log "[$m] fp vastgelegd (run=[$fp] was=[$cur]) -> healthy=1, fail=0"
        fi
        g_write_state && g_boots_line "verdict=$m:ok@$t" || g_log "[$m] fp-schrijf mislukt"
    fi
}
verdict_unhealthy() {
    m=$1; dir=$2; t=$3
    g_san_g "$m"; eval "st=\${ST_mod_${G_SAN}_mode:-}"
    case "$st" in
        proven)
            g_state_set "$m" mode trial
            g_state_set "$m" fail 1
            g_state_set "$m" healthy 0
            g_log "[$m] proven INGETROKKEN @${t}s -> trial fail=1"
            ;;
        trial)
            g_san_g "$m"; eval "f=\${ST_mod_${G_SAN}_fail:-}"; g_isnum "$f" || f=0
            g_state_set "$m" fail $((f + 1))
            check_maxfail "$m"
            ;;
    esac
    g_write_state
    g_boots_line "verdict=$m:fail@$t"
}
check_maxfail() {
    m=$1
    g_san_g "$m"; _san=$G_SAN; eval "mf=\${MP_${_san}_maxfail:-}"; g_isnum "$mf" || mf=3
    eval "f=\${ST_mod_${_san}_fail:-}"; g_isnum "$f" || f=0
    if [ "$f" -ge "$mf" ]; then
        g_state_set "$m" mode off-auto
        g_sanitize_waarde_g "fail${f}-ge-maxfail${mf}"; g_state_set "$m" why "$SV"
        g_log "[$m] fail $f >= $mf -> off-auto"
    fi
    g_san_g "$m"; eval "ms=\${MP_${G_SAN}_maxshort:-}"; g_isnum "$ms" || ms=20
    eval "s=\${ST_mod_${G_SAN}_short:-}"; g_isnum "$s" || s=0
    st=$(g_state_get "$m" mode)
    if [ "$st" = proven ] && [ "$s" -ge "$ms" ]; then
        g_state_set "$m" mode trial
        g_state_set "$m" fail 1
        g_log "[$m] short $s >= maxshort $ms -> proven ingetrokken"
    fi
}
soak_update() {
    changed=0
    for m in "$G_RUN_DIR"/*; do m=${m##*/}; [ -e "$G_RUN_DIR/$m" ] || continue
        g_san_g "$m"; _san=$G_SAN; eval "st=\${ST_mod_${_san}_mode:-}"
        case "$st" in trial|proven) ;; *) continue ;; esac
        eval "soak=\${ST_mod_${_san}_soak_s:-}"; g_isnum "$soak" || soak=0
        g_state_set "$m" soak_s $((soak + 600))
        changed=1
    done
    [ "$changed" = 1 ] && g_write_state
}

# ---- WATCH-FASE --------------------------------------------------------------------------------
if [ "$MODE" = watch ]; then
    g_load_conf
    g_rotate_log
    echo $$ > "$G_TMP/pid" 2>/dev/null
    g_log "==== watch ==== guard $G_VERSION"
    if ! g_read_state "$G_STATEFILE"; then
        if g_read_state "$G_STATEBAK"; then g_log "watch: state uit .bak geladen"
        else g_log "watch: state ongeldig -> stoppen"; exit 0; fi
    fi
    g_load_modules >/dev/null
    MAXW=$G_CONF_MAXWATCH_S
    l3_done=0
    it=0
    mkdir -p "$G_TMP/verdict" 2>/dev/null   # B2: een oordeel per module per boot
    while :; do
        g_upd; t=$G_UP
        [ "$t" -lt "$MAXW" ] || break
        if [ -n "${G_HARNESS:-}" ]; then
            it=$((it + 1)); [ "$it" -gt 5 ] && break
        fi
        # L2: stick in systeem-mounts
        hits=$(g_stick_in_system_mounts) && hrc=0 || hrc=1   # 1 subshell per poll (acceptabel: 1x/2-10s)
        if [ "$hrc" = 1 ]; then
            g_log "watch: stick in systeem-mounts: $hits @${t}s"
            # RONDE 2b punt 3: AA-OFF (of OEMPLUS-OFF = "all") zet OOK de kit-marker
            # /data_persist/dev/aa/DISABLE, zodat kit 3.1 aa-early.sh de AA-patch ook uitzet
            # (AA blijft op kit 3.1; de guard beheert alleen de UI, maar de stick is de
            # noodgreep voor alle mods). Teruggelezen voordat de vlag als gezet telt.
            case " $hits " in
                *" all "*|*" aa "*)
                    _aa=${G_AA_DIR:-/data_persist/dev/aa}
                    if [ -d "$_aa" ]; then
                        echo "guard-l2 $(g_up_cs)" > "$_aa/DISABLE" 2>/dev/null && sync 2>/dev/null
                        if [ -s "$_aa/DISABLE" ]; then
                            g_log "watch: kit-marker $_aa/DISABLE gezet (AA-OFF/OEMPLUS-OFF)"
                        else
                            g_log "watch: kit-marker $_aa/DISABLE NIET schrijfbaar (alleen log)"
                        fi
                    fi
                    ;;
            esac
            _hitmnt=0
            for m in "$G_RUN_DIR"/*; do m=${m##*/}; [ -e "$G_RUN_DIR/$m" ] || continue
                if hit_module "$m" "$hits"; then
                    usb_off "$m" "l2" || true
                    _hitmnt=1   # RONDE 2 fix (B3): L3 alleen als een DOOR DE STICK GERAAKTE module gemount was
                fi
            done
            # getroffen maar NIET gemount: ook off-usb (plakt) zodat de volgende boot skip
            for e in ${MODS:-}; do
                m=${e%%:*}
                g_is_run "$m" && continue
                if hit_module "$m" "$hits"; then
                    g_san_g "$m"; eval "_st=\${ST_mod_${G_SAN}_mode:-}"; [ "$_st" = off-usb ] || usb_off "$m" "l2"
                fi
            done
            # RONDE 2b punt 3: L3 herstart ALLEEN als er werkelijk gemount was deze boot
            # (run-marker aanwezig). Anders zou een stick op een systeem zonder mount een
            # herstart-lus kunnen veroorzaken.
            if [ "$l3_done" = 0 ] && [ "$G_CONF_L3" = 1 ]; then
                # RONDE 2 fix (B3): herstart ALLEEN als een door de stick getroffen
                # module ook echt gemount was (_hitmnt). AA-OFF raakt geen UI-module
                # -> geen herstart meer (de kit-marker DISABLE werkt vanaf de volgende
                # boot, en dat is genoeg). Anders: herstartlus tot de crashteller stopt.
                [ "${_hitmnt:-0}" = 1 ] && {
                    l3_done=1
                    g_log "L3 (watch): automatische herstart (door de stick getroffen module gemount)"
                    echo l3 > "$G_TMP/l3" 2>/dev/null; sync 2>/dev/null
                    reboot 2>/dev/null || $G_JCI/scripts/resetboard 2>/dev/null
                    g_log "L3: herstart-commando gaf geen effect (geen lus)"
                }
            fi
        fi
        # ON-bestanden heffen off-usb op (OFF wint als beide aanwezig - hier: alleen als geen OFF-hit)
        if [ "$hrc" != 1 ]; then
            ons=$(g_stick_on_in_system_mounts) && orc=0 || orc=1
            # RONDE 2 fix (M2): ON-stick heft alleen off-usb op als de why met 'stick-'
            # begint (dus door een OFF-stick ontstaan). Een module die off/off-user was
            # (nooit off-usb geweest) wordt NOOIT door een ON-stick aangezet.
            if [ "$orc" = 1 ]; then
                for e in ${MODS:-}; do m=${e%%:*}
                    g_san_g "$m"; eval "st=\${ST_mod_${G_SAN}_mode:-}"
                    [ "$st" = off-usb ] || continue
                    eval "wy=\${ST_mod_${G_SAN}_why:-}"
                    case "$wy" in stick-*) ;; *) g_log "watch: $m off-usb NIET opgeheven (why='$wy' niet stick-*)"; continue ;; esac
                    eval "uk=\${MP_${G_SAN}_usbkey:-}"; [ -n "$uk" ] || uk=$m; g_lower_g "$uk"; uk=$G_LOWER
                    case " $ons " in *" all "*|*" $uk "*) g_log "watch: $m off-usb opgeheven door ON-stick"; rearm_to_trial "$m" ;; esac
                done
            fi
        fi
        # RONDE 2 fix (B2): inetd voor het Terminal-item (127.0.0.1:9997) - de stock
        # gui-early startte die na 20 s, na de shim-wissel deed niemand het meer.
        # Een keer per boot zodra t >= 20 en uiterm of uib2 gemount is; uiterm is
        # eigenaar van de inetd-logica (ook als uib2 gemount is - de B2-kopie
        # bevat de Terminal-patch al, maar de listener moet er wel zijn).
        if [ ! -e "$G_TMP/inetd" ] && [ "$t" -ge 20 ]; then
            if g_is_run uiterm || g_is_run uib2; then
                udir=$(g_mod_dir uiterm)
                if [ -n "$udir" ]; then
                    AA_M="$udir"; export AA_M
                    TMPAA=${G_TMPAA:-/tmp/oemplus/aa}; export TMPAA
                    MOUNTS="$G_MOUNTS"; export MOUNTS
                    PROC="$G_PROC"; export PROC
                    RUN="$G_RUN"; export RUN
                    UPTIME="$G_PROC/uptime"; export UPTIME
                    G_LOG="$G_LOG"; export G_LOG
                    MODNAME=uiterm; export MODNAME
                    T0="$t"; export T0
                    # uitrol 03-12: NIET via g_run_timed - onder nice 19 tijdens de Opera-start werd
                    # de 3 s-timeout altijd geraakt (rc 143, inetd nooit gestart). start_inetd zelf
                    # blokkeert niet (inetd gaat via setsid op de achtergrond), dus losgekoppeld starten.
                    g_start_bg $G_SH "$udir/mod.sh" start_inetd
                    touch "$G_TMP/inetd" 2>/dev/null
                    g_log "watch: inetd-trigger start_inetd @${t}s (uiterm eigenaar, uib2/uiterm gemount, async)"
                fi
            fi
        fi
        # gezond-oordeel per gemounte module - B2: max EEN oordeel per module per boot
        for m in "$G_RUN_DIR"/*; do m=${m##*/}; [ -e "$G_RUN_DIR/$m" ] || continue
            [ -e "$G_TMP/verdict/$m" ] && continue
            g_san_g "$m"; eval "ha=\${MP_${G_SAN}_health_at:-}"; g_isnum "$ha" || ha=180
            [ "$t" -ge "$ha" ] || continue
            run_mod "$m" health "$t"
            hrc=$?
            case $hrc in
                0) verdict_healthy "$m" "$(g_mod_dir "$m")" "$t" ; touch "$G_TMP/verdict/$m" 2>/dev/null ;;
                1) verdict_unhealthy "$m" "$(g_mod_dir "$m")" "$t" ; touch "$G_TMP/verdict/$m" 2>/dev/null ;;
                3) : ;;
                2) verdict_unhealthy "$m" "$(g_mod_dir "$m")" "$t (rc2)" ; touch "$G_TMP/verdict/$m" 2>/dev/null ;;
            esac
        done
        # soak-update elke 600 s voor gezonde modules in trial/proven
        if [ $((t % 600)) -lt 10 ]; then soak_update; fi
        # poll-interval: harnas = statische uptime, geen echte sleep
        if [ -n "${G_HARNESS:-}" ]; then :; else [ "$t" -lt 200 ] && sleep 2 || sleep 10; fi
    done
    g_upd; g_log "watch klaar @${G_UP}s"
    exit 0
fi

echo "guard.sh: onbekende mode '$MODE'" >&2
exit 1
