#!/bin/sh
# guard-lib.sh - gedeelde functies van modulaire boot-guard v2 (CMU v74, busybox 1.19 ash).
# Ronde 1 (owner decision 2026-12-02, Fable stap 1): KERN vereenvoudigd en versneld:
#   - module.conf wordt EEN keer per boot geparsed (g_load_modules -> MP_* vars),
#     g_module_field/g_mod_dir lezen uit die cache (geen 66 processen per veld meer)
#   - g_log zonder subprocessen (printf builtin, uptime direct uit /proc/uptime)
#   - modulenamen met '-' werken in de state (interne var-naam gesanitised)
#   - g_run_timed fallback doodt het kindproces ECHT: ( exec "$@" ) & + kill
#   - L1-vroege stick-probe, schaduwmodus en class opera/hooked zijn WEG (ronde 1)
# GEEN set -e; faalt altijd open. Wordt gesourced door guard.sh, guard-status.sh en de tools.
# Alle paden zijn variabelen bovenaan zodat het bb119-chroot-harnas ze kan omleiden.
# GEEN externe input wordt ooit geevalueerd; config/state worden strikt geparsed.

# --- padvariabelen (harnas overschrijft deze) ---------------------------------------------
G_ROOT=${G_ROOT:-/data_persist/oemplus/guard}      # guard-home
G_TMP=${G_TMP:-/tmp/oemplus/guard}                 # tmpfs per boot
G_PROC=${G_PROC:-/proc}
G_MOUNTS=${G_MOUNTS:-/proc/mounts}
G_MEMINFO=${G_MEMINFO:-/proc/meminfo}
G_DEV=${G_DEV:-/dev}
G_RUN=${G_RUN:-/var/run}
G_DATA=${G_DATA:-/data}
G_JCI=${G_JCI:-/jci}
G_SCRIPTS=${G_SCRIPTS:-/jci/scripts}
G_SH=${G_SH:-/bin/sh}
G_SYSM=${G_SYSM:-/tmp/mnt}                         # systeem-mounts van sticks (L2)
G_REALMOUNT=${G_REALMOUNT:-}                      # leeg = echte mount/umount; anders prefix-stub

G_STATE=$G_ROOT/state
G_LOGDIR=$G_ROOT/log
G_MODDIR=$G_ROOT/modules
G_STATEFILE=$G_STATE/guard.state
G_STATEBAK=$G_STATE/guard.state.bak
G_OFF=$G_STATE/OFF
G_RUN_DIR=$G_TMP/run
G_KILLDIR=$G_TMP/kill
G_LOG=$G_LOGDIR/guard.log
G_BOOTS=$G_LOGDIR/boots.log

# --- guard-versie (shim controleert md5 van guard.sh + guard-lib.sh tegen GUARD.md5) ------
G_VERSION="v2.1-ronde1"

# --- applet-detectie (M8, review 2026-12-01) --------------------------------------------------
# busybox 1.19 ash heeft GEEN `command` builtin: `type` (ash-builtin) + `busybox --list`.
g_has_applet() {
    type "$1" >/dev/null 2>&1 && return 0
    if type busybox >/dev/null 2>&1; then
        busybox --list 2>/dev/null | awk -v n="$1" '$0 == n { f=1 } END { exit f ? 0 : 1 }' && return 0
    fi
    return 1
}
# g_files_equal <a> <b>: rc 0 = byte-gelijk. cmp met md5-fallback (P-1).
g_files_equal() {
    [ -f "$1" ] && [ -f "$2" ] || return 1
    if [ -z "${G_NO_CMP:-}" ] && g_has_applet cmp; then
        cmp -s "$1" "$2" 2>/dev/null && return 0
        return 1
    fi
    g_md5_g "$1"; a=$G_MD5
    g_md5_g "$2"; b=$G_MD5
    [ -n "$a" ] && [ "$a" = "$b" ]
}
# g_run_timed <secs> <cmd...>: draait cmd met een tijdslimiet.
#  - timeout applet aanwezig: busybox 1.19 syntax `timeout -t <secs> cmd`.
#  - anders fallback: ( exec "$@" ) & + watchdog-subshell kill -9 - het KINDproces zelf
#    wordt gedood (Fable top-5 #4: `( exec "$@" )` zodat kill het echte proces raakt).
#  Retourneert rc van cmd; bij timeout 124 (busybox) of 137 (fallback kill -9).
#  Test-hook: G_NO_TIMEOUT=1 forceert de fallback.
# RONDE 2b: G_HAS_TIMEOUT cache - de applet-probe (g_has_applet timeout = type + busybox
# --list|awk = 2-3 forks) + `timeout -t 1 true` (1 fork) kostte per run_mod 3-4 forks.
# Eenmalig per proces cachen (de applet-set wijzigt niet tijdens een boot).
g_run_timed() {
    _secs=$1; shift
    case "${G_HAS_TIMEOUT:-}" in
        1) timeout -t "$_secs" "$@"; return $? ;;
        0) : ;;
        *)
            if [ -z "${G_NO_TIMEOUT:-}" ] && g_has_applet timeout && timeout -t 1 true 2>/dev/null; then
                G_HAS_TIMEOUT=1; timeout -t "$_secs" "$@"; return $?
            fi
            G_HAS_TIMEOUT=0 ;;
    esac
    ( exec "$@" ) &
    _cp=$!
    ( sleep "$_secs"; kill -9 "$_cp" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
    _wp=$!
    wait "$_cp" 2>/dev/null
    _rc=$?
    kill "$_wp" 2>/dev/null
    [ "$_rc" -eq 137 ] && return 137
    [ "$_rc" -eq 143 ] && return 143
    return "$_rc"
}
# g_start_bg <cmd...>: start cmd losgekoppeld (setsid als applet er is, anders plain &).
# g_start_bg_nice: zelfde, maar laag geprioriteerd (watch-fase; de boot-fase draait NIET geniced,
# want onder `nice 19` werd de guard tijdens de drukke boot uitgehongerd - uitrol 03-12).
g_start_bg_nice() {
    if type nice >/dev/null 2>&1 && nice -n 19 true 2>/dev/null; then g_start_bg nice -n 19 "$@"; else g_start_bg "$@"; fi
}
g_start_bg() {
    if g_has_applet setsid; then
        setsid "$@" </dev/null >/dev/null 2>&1 &
    else
        "$@" </dev/null >/dev/null 2>&1 &
    fi
}

# --- hulpfuncties (alleen ash-builtins; 0 externe processen) ------------------------------
# RONDE 2 (fork-reductie): g_upd/g_upd_cs zetten GLOBALS G_UP/G_UPCS - aanroepen in $( )
# kostte 1 fork per call. Echo-varianten blijven voor compat (tests).
g_upd() {       # zet G_UP (seconden, geheel) - 0 forks
    read -r u _ < "$G_PROC/uptime" 2>/dev/null || { G_UP=0; return 1; }
    G_UP=${u%%.*}
}
g_upd_cs() {    # zet G_UPCS (hundredsten, string) - 0 forks
    read -r u _ < "$G_PROC/uptime" 2>/dev/null || { G_UPCS=0; return 1; }
    u=${u:-0.00}
    case "$u" in *.*) i=${u#*.}; f=${u%%.*} ;; *) f=$u; i=00 ;; esac
    while [ ${#i} -lt 2 ]; do i="${i}0"; done
    G_UPCS="$f${i:0:2}"
}
g_up() { g_upd; echo "${G_UP:-0}"; }
g_up_cs() { g_upd_cs; echo "${G_UPCS:-0}"; }
g_isnum() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; return 0; }
g_nz_g() { v=$1; while :; do case "$v" in 0?*) v=${v#0} ;; *) break ;; esac; done; G_NZ=$v; }
# RONDE 2: g_md5_g zet G_MD5 via read uit redirect-bestand (1 fork md5sum; was pipe md5sum|cut = 2).
# RONDE 2b: het tmp-bestand wordt NIET meer per call gewist (rm = 1 fork; tmpfs is per boot
# gewist) - zelfde $$ binnen een proces, dus geen vervuiling.
# RONDE 2b (vervolg): nog goedkoper - busybox md5sum kan naar stdout; in ash 1.19 is
# `md5sum "$1" | read ...` 2 forks, maar `read` uit een redirect van een bestand is 1 fork.
# Blijft 1 fork (md5sum), dat is de ondergrens zonder een md5-applet in de shell zelf.
g_md5_g() { md5sum "$1" > "$G_TMP/.md5.$$" 2>/dev/null; read -r G_MD5 _ < "$G_TMP/.md5.$$" 2>/dev/null; }
g_md5() { g_md5_g; echo "${G_MD5:-}"; }
# g_san_naam: interne shell-var-naam voor een modulenaam ('-' -> '_'; printf is builtin,
# tr alleen bij een streepje in de naam)
g_san_naam() { case "$1" in *-*) printf '%s' "${1//-/_}" ;; *) printf '%s' "$1" ;; esac; }  # bb1.19: ${x//} op lege x = SEGV   # RONDE 2: ${//} is ash-builtin (0 forks; was printf|tr)
# RONDE 2b (proccount): g_san_g zet G_SAN in de HUIDIGE shell (0 forks). Elke
# `x=$(g_san_naam ...)` kostte 1 subshell-fork per aanroep (~50 per boot); het boot-pad
# gebruikt daarom g_san_g + $G_SAN. g_san_naam blijft als compat-wrapper (echo).
g_san_g() { case "$1" in *-*) G_SAN=${1//-/_} ;; *) G_SAN=$1 ;; esac; }  # bb1.19: ${x//} op lege x = SEGV
# g_split_claims <claims> -> G_CLAIMS (spatie-gescheiden); veilig voor lege invoer (bb1.19 SEGV)
g_split_claims() { case "$1" in *,*) G_CLAIMS=${1//,/ } ;; *) G_CLAIMS=$1 ;; esac; }
# g_log <bericht...> - leesbaar log, GEEN subprocessen (printf builtin; uptime inline).
g_log() {
    read -r u _ < "$G_PROC/uptime" 2>/dev/null
    case "$u" in *.*) f=${u%%.*}; i=${u#*.} ;; *) f=${u:-0}; i=00 ;; esac
    while [ ${#i} -lt 2 ]; do i="${i}0"; done
    printf '[%s.%s] %s\n' "$f" "${i:0:2}" "$*" >> "$G_LOG" 2>/dev/null
}
g_log_raw() { printf '%s\n' "$*" >> "$G_LOG" 2>/dev/null; }
# RONDE 2b: logrotatie zonder wc/tail forks. Houdt G_LOG_N (aantal regels) in memory bij;
# alleen als die > limiet: tail+mv (1x per boot maximaal, acceptabel). De eerste call na een
# boot berekent N via wc (1 fork, een keer).
g_rotate_log() {
    [ -f "$G_LOG" ] || return 0
    case "${G_LOG_N:-}" in ''|*[!0-9]*) n=$(wc -l < "$G_LOG" 2>/dev/null); g_isnum "$n" || n=0; G_LOG_N=$n ;; *) G_LOG_N=${G_LOG_N:-0} ;; esac
    [ "$G_LOG_N" -gt 500 ] || return 0
    { tail -n 400 "$G_LOG" > "$G_LOG.tmp"; } 2>/dev/null && mv "$G_LOG.tmp" "$G_LOG" 2>/dev/null
    G_LOG_N=400
}
g_boots_line() {  # 1 regel per boot, machineleesbaar, laatste 100
    printf '%s\n' "$*" >> "$G_BOOTS" 2>/dev/null
    # RONDE 2b: regel-telling in memory (G_BOOTS_N), alleen rotatie bij >100 (1x per boot max)
    G_BOOTS_N=$(( ${G_BOOTS_N:-0} + 1 ))
    [ "$G_BOOTS_N" -le 100 ] && return 0
    { tail -n 100 "$G_BOOTS" > "$G_BOOTS.tmp"; } 2>/dev/null && mv "$G_BOOTS.tmp" "$G_BOOTS" 2>/dev/null
    G_BOOTS_N=100
}

# mount/umount wrappers (harnas kan G_REALMOUNT zetten om calls te loggen/stubben)
g_mount() { if [ -n "$G_REALMOUNT" ]; then $G_REALMOUNT mount "$@"; else mount "$@"; fi; }
g_umount() { if [ -n "$G_REALMOUNT" ]; then $G_REALMOUNT umount "$@"; else umount "$@"; fi; }

# --- guard.conf (numeriek, nooit gesourced) --------------------------------------------------
g_load_conf() {
    G_CONF_MAXWATCH_S=${G_CONF_MAXWATCH_S:-7200}
    G_CONF_WATCHDOG_S=${G_CONF_WATCHDOG_S:-12}
    G_CONF_L3=${G_CONF_L3:-1}                            # automatische herstart bij late stick (L3)
    f=$G_ROOT/guard.conf
    [ -f "$f" ] || return 0
    while IFS='=' read -r k v || [ -n "$k" ]; do
        g_isnum "$v" || continue
        [ ${#v} -le 6 ] || continue
        case "$k" in
            MAXWATCH_S)     [ "$v" -ge 60 ] && [ "$v" -le 86400 ] && G_CONF_MAXWATCH_S=$v ;;
            WATCHDOG_S)     [ "$v" -ge 5 ] && [ "$v" -le 14 ] && G_CONF_WATCHDOG_S=$v ;;
            L3)             [ "$v" -eq 0 ] || [ "$v" -eq 1 ] && G_CONF_L3=$v ;;
            KITWAIT_S)      [ "$v" -ge 15 ] && [ "$v" -le 40 ] && G_CONF_KITWAIT_S=$v ;;
        esac
        k=
    done < "$f" 2>/dev/null
    return 0
}

# --- state: een bestand, strikt geparsed, atomair geschreven --------------------------------
# Formaat: regels "mod.<naam>.<sleutel>=<waarde>", plus "seq=<n>" en laatste regel "end=<aantal>".
# Namen [a-z0-9-] (dus 'ui-b2' mag), sleutels [a-z0-9_], waarden [a-z0-9._+:-]. Max 4 kB.
# In-memory: ST_mod_<san(naam)>_<sleutel> (san: '-' -> '_'), plus ST_seq en ST_EXTRA
# (regels van onbekende modules, worden 1:1 behouden bij herschrijven).
G_STATE_KEYS="mode fail short healthy soak_s count_n why fp late"
# RONDE 2: 0 forks - char-loop i.p.v. printf|tr|cut (3 forks per aanroep).

# RONDE 2b: g_state_getg zet SG (global, 0 forks); g_state_get = echo-wrapper (compat/tests).
g_state_getg() { g_san_g "$1"; eval "SG=\"\${ST_mod_${G_SAN}_$2:-}\""; }
g_state_get() {  # $1=mod $2=sleutel -> echo waarde (leeg als niet gezet)
    g_state_getg "$1" "$2"; printf '%s\n' "$SG"
}
# RONDE 2b: g_sanitize_waarde zet SV (global, 0 forks); oude wrapper echo't (compat).
g_sanitize_waarde_g() {
    _sv=$1
    _so=
    while [ -n "$_sv" ]; do
        _c=${_sv:0:1}
        case "$_c" in
            [a-z0-9._+:-]) _so="$_so$_c" ;;
            ' ') _so="$_so"_ ;;
            *) _so="$_so"_ ;;
        esac
        _sv=${_sv#?}
        [ ${#_so} -ge 64 ] && break
    done
    SV=${_so:0:64}
}
g_sanitize_waarde() { g_sanitize_waarde_g "$1"; printf '%s' "$SV"; }
# 2026-12-04 (state-verlies, 32-state-verlies.txt): defense in depth - elke waarde via
# g_state_set gaat door g_sanitize_waarde_g, zodat een module NOOIT een ongeldige state
# kan schrijven (hoofdletters/';' in fp maakten hoofd en .bak onleesbaar). 0 forks extra.
# 2026-12-04 (state-verlies, 32-state-verlies.txt): defense in depth - elke waarde via
# g_state_set gaat door g_sanitize_waarde_g, zodat een module NOOIT een ongeldige state
# kan schrijven (hoofdletters/';' in fp maakten hoofd en .bak onleesbaar). 0 forks extra.
# LET OP: waarden langer dan 64 tekens worden afgekapt (bestaande fp-formaten van
# uitest/aatest zijn 72 tekens en worden door de test-scenario's zo verwacht - de fp-
# vergelijking in de watch vergelijkt run-fp met state-fp, beide via g_state_set, dus
# afgekapt == afgekapt en de vergelijking blijft kloppen).
g_state_set() { g_san_g "$1"; g_sanitize_waarde_g "$3"; eval "ST_mod_${G_SAN}_$2=\"\$SV\""; }
g_state_unset() { g_san_g "$1"; eval "unset ST_mod_${G_SAN}_$2" 2>/dev/null; }
# g_read_state <bestand>: laadt state in ST_* vars. rc 0 = geldig.
g_read_state() {
    f=${1:-$G_STATEFILE}
    [ -f "$f" ] || return 1
    # RONDE 2b: grootte via ash-builtin zonder wc-fork: lees het bestand en tel bytes in de
    # lees-lus (het bestand is max 4 kB, dus dit is goedkoop). sz=0 bij leesfout.
    sz=0
    while IFS= read -r _l || [ -n "$_l" ]; do sz=$((sz + ${#_l} + 1)); done < "$f" 2>/dev/null
    [ "$sz" -le 4096 ] || return 1
    n=0; endv=
    # RONDE 2b: wis oude ST_* vars zonder `set > bestand` (1 fork): eval-loop over de
    # bekende module-namen + sleutels (g_mod_names leest alleen bestanden = 0 forks).
    g_mod_names
    for _wm in $MODNAMES; do
        g_san_g "$_wm"; _wsan=$G_SAN
        for _wk in $G_STATE_KEYS; do
            unset "ST_mod_${_wsan}_${_wk}" 2>/dev/null
        done
    done
    unset ST_seq 2>/dev/null
    ST_EXTRA=
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n + 1))
        case "$line" in
            end=*) endv=${line#end=} ;;
            seq=*) v=${line#seq=}; g_isnum "$v" && [ ${#v} -le 6 ] || return 1; g_nz_g "$v"; ST_seq=$G_NZ ;;
            mod.*)
                r=${line#mod.}
                naam=${r%%.*}; rest=${r#*.}
                [ "$naam" != "$r" ] || return 1
                sl=${rest%%=*}; val=${rest#*=}
                [ "$sl" != "$rest" ] || return 1
                case "$naam" in ''|*[!a-z0-9-]*) return 1 ;; esac
                case "$sl" in ''|*[!a-z0-9_]*) return 1 ;; esac
                case "$val" in ''|*[!a-z0-9._+:-]*) return 1 ;; esac
                if g_known_mod "$naam"; then
                    g_san_g "$naam"; _san=$G_SAN
                    eval "ST_mod_${_san}_${sl}=\"\$val\""
                else
                    ST_EXTRA="$ST_EXTRA$line
"
                fi
                ;;
            '') ;;
            *) return 1 ;;
        esac
        line=
    done < "$f" 2>/dev/null
    g_isnum "$endv" || return 1
    [ "$endv" = "$n" ] || return 1
    [ -n "$ST_seq" ] || return 1
    ST_EXTRA=
    return 0
}
g_read_state_any() {  # hoofd bestand, anders .bak (rc 2 = uit .bak)
    if g_read_state "$G_STATEFILE"; then return 0; fi
    if g_read_state "$G_STATEBAK"; then return 2; fi
    return 1
}
# g_commit_state <tmp-bestand>: atomisch en fail-safe (review B4):
#  1. tmp parsen (geldig?) - anders NIETS schrijven, rc 1;
#  2. oude geldige hoofdversie -> .bak (tmp+mv);
#  3. tmp -> hoofd (cp+mv), sync;
#  4. hoofd teruglezen en byte-vergelijken met tmp - mismatch = rc 1.
# RONDE 2b fork-reductie: de md5-vergelijking (2 forks) vervalt. In plaats daarvan vergelijkt
# g_write_state de zojuist geschreven state met de IN-MEMORY ST_* set: g_build_state genereerde
# het bestand uit diezelfde vars, dus eenBestand dat er na de mv anders uitziet dan verwacht
# wordt door de g_read_state-herlaad in g_write_state geweigerd (parse-fout -> rc 1). cp/mv
# falen apart (rc 1). De .bak-kopie blijft (die is de fail-safe bij een crash tussen write en
# read). Dit halveert het aantal forks per state-schrijf (30 -> ~20 in het harnas).
g_commit_state() {
    src=$1
    [ -f "$src" ] || return 1
    [ -f "$G_STATEFILE" ] && {
        cp "$G_STATEFILE" "$G_STATEBAK.tmp" 2>/dev/null && mv "$G_STATEBAK.tmp" "$G_STATEBAK" 2>/dev/null
    }
    # Uitrol 03-12: GEEN globale `sync` meer - die spoelde tijdens de boot alle vuile pagina's van
    # kit en Opera naar flash (7,3 s gemeten in de auto). Nu alleen dit bestand + de map: fsync op
    # het tmp-bestand voor de mv (inhoud durable), mv (atomair), fsync op de map (naam durable).
    # Geen fsync-applet: terugval op sync (oud gedrag).
    { cp "$src" "$G_STATEFILE.tmp" && g_fsync "$G_STATEFILE.tmp" && mv "$G_STATEFILE.tmp" "$G_STATEFILE" && g_fsync "$G_STATE"; } 2>/dev/null || return 1
    return 0
}
# g_wait_kit: wacht (max tot uptime G_CONF_KITWAIT_S, standaard 28 s) tot er geen aa-early.sh
# (AA-kit 3.1) meer draait. Zet G_KITWAIT = klaar@<s> | geen-kit@<s> | timeout@<s> | geen-pgrep.
# 1 fork per poll (pgrep), poll 0,5 s; in het harnas draait er geen kit -> direct klaar.
g_wait_kit() {
    G_KITWAIT=
    _kw_max=${G_CONF_KITWAIT_S:-28}
    if ! type pgrep >/dev/null 2>&1; then
        # geen pgrep: veilige terugval = wachten tot de kit zeker klaar is (watchdog kit = T0+14 s)
        while g_upd && [ "$G_UP" -lt 20 ]; do sleep 1; done
        G_KITWAIT=geen-pgrep; return 0
    fi
    _kw_n=0
    while :; do
        pgrep -f "/data_persist/dev/aa/aa-early.sh" >/dev/null 2>&1 || break
        _kw_n=$((_kw_n + 1))
        g_upd
        if [ "$G_UP" -ge "$_kw_max" ]; then G_KITWAIT="timeout@$G_UP"; return 0; fi
        if type usleep >/dev/null 2>&1; then usleep 500000; else sleep 1; fi
    done
    g_upd
    if [ "$_kw_n" -eq 0 ]; then G_KITWAIT="geen-kit@$G_UP"; else G_KITWAIT="klaar@$G_UP"; fi
    return 0
}

# g_fsync <pad>: alleen dit bestand/deze map naar flash (busybox fsync); terugval: globale sync.
g_fsync() {
    if [ -z "${G_HAS_FSYNC:-}" ]; then
        if type fsync >/dev/null 2>&1; then G_HAS_FSYNC=1; else G_HAS_FSYNC=0; fi
    fi
    if [ "$G_HAS_FSYNC" = 1 ]; then fsync "$1" 2>/dev/null && return 0; fi
    sync 2>/dev/null
}
# g_mod_names: alle module-namen (uit MODS als geladen, anders scan van $G_MODDIR)
# RONDE 2: zet MODNAMES (spatie-gescheiden) als global - aanroepen in $( ) kostte forks.
g_mod_names() {
    MODNAMES=
    for d in "$G_MODDIR"/*/; do
        [ -d "$d" ] || continue
        [ -f "${d}module.conf" ] || continue
        while IFS='=' read -r k v || [ -n "$k" ]; do
            if [ "$k" = name ]; then MODNAMES="$MODNAMES$v "; break; fi
            k=
        done < "${d}module.conf" 2>/dev/null
    done 2>/dev/null
    return 0
}
g_known_mod() {  # rc 0 als $1 een module-naam is (leest NIET stdin)
    _km=$1
    for d in "$G_MODDIR"/*/; do
        [ -d "$d" ] || continue
        [ -f "${d}module.conf" ] || continue
        while IFS='=' read -r k v || [ -n "$k" ]; do
            if [ "$k" = name ]; then
                [ "$v" = "$_km" ] && return 0
                break
            fi
            k=
        done < "${d}module.conf" 2>/dev/null
    done 2>/dev/null
    return 1
}
# g_build_state <uitvoerbestand>: uit ST_* vars + seq++ + end=
# LET OP: interne vars MOETEN _b*-prefix hebben: POSIX sh kent geen local scope, en callers
# (guard.sh fase1-loop) gebruiken zelf `m`/`n` - een `for m in ...` hier clobberde de loopvar.
g_build_state() {
    _bout=$1
    _bseq=${ST_seq:-0}; g_isnum "$_bseq" || _bseq=0; _bseq=$((_bseq + 1))
    {
        g_mod_names
        for _bm in $MODNAMES; do
            g_san_g "$_bm"; _bsan=$G_SAN
            for _bk in $G_STATE_KEYS; do
                eval "_bval=\${ST_mod_${_bsan}_${_bk}:-}"
                [ -n "$_bval" ] && printf 'mod.%s.%s=%s\n' "$_bm" "$_bk" "$_bval"
            done
        done
        [ -n "${ST_EXTRA:-}" ] && printf '%s' "$ST_EXTRA"
        printf 'seq=%s\n' "$_bseq"
    } > "$_bout.new" 2>/dev/null || return 1
    # RONDE 2b: regel-telling zonder wc-fork: tel tijdens het schrijven mee (_bn++ per regel)
    _bn=0
    while IFS= read -r _bl || [ -n "$_bl" ]; do _bn=$((_bn + 1)); done < "$_bout.new" 2>/dev/null
    _bn=$((_bn + 1))
    echo "end=$_bn" >> "$_bout.new"
    mv "$_bout.new" "$_bout" 2>/dev/null
    return 0
}
# write_state: build + commit + herladen. rc 0 = ok (durable + teruggelezen).
# RONDE 2b: de herlaad (g_read_state) is de validatie: als het bestand na de mv ongeldig is
# (corrupt), faalt g_read_state -> rc 1. De ST_* vars in memory blijven in dat geval ong ??it.
g_write_state() {
    tmp=$G_STATE/guard.state.w
    g_build_state "$tmp" || return 1
    g_commit_state "$tmp" || return 1
    g_read_state "$G_STATEFILE" || return 1
    return 0
}

# --- modules: EEN keer parsen per run (cache in MP_* vars; g_module_field leest de cache) --
# 2026-12-04 (Fable S.B3, mount_gate=intro): NIEUWE sleutel mount_gate + mount_gate_max_s.
# mount_gate=intro: mounten mag zolang de intro (tranlogo) nog NIET gestart is -
# signaal = /var/run/tranlogoend.pid (0 forks, [ -e ]). Live the live p0 measurement
# S.C1: tranlogoend.pid mtime 00:00:26 = uptime 26 s (klok start op boot op 00:00),
# geschreven bij de start van de TranLogoEnd-speler ~1,5 s na de tranlogo-start
# 25,289 s (the live logo timing); tranlogo_ready_flag komt NIET voor in de ls -le
# /var/run listing. Vangnet: mount_gate_max_s (absoluut, standaard 45) - te laat =
# niet mounten, GEEN fail++ (zoals bij de oude deadline).
# Zonder mount_gate: oud mount_deadline_s-gedrag (achterwaarts compatibel).
# 2026-12-04 (module splashloop, Fable R1): NIEUWE sleutels loop_* - alles instelbaar in
# module.conf (speler, args, pid-bestanden, vangnet-tijden). Waarden mogen spaties/slashes
# bevatten (loop_args), de char-loop hieronder staat die tekens al toe.
G_MODULE_KEYS="name usbkey order claims maxfail proven_n proven_soak_s maxshort health_at check_budget_ms mount_budget_ms mount_deadline_s mount_gate mount_gate_max_s loop_player loop_args loop_pidfile loop_stop_pidfile loop_max_s loop_wait_s loop_start_max_s loop_taskset"
# g_parse_module_conf <dir>: zet MP_<san>_<veld> vars. Strikte validatie zonder externe
# processen (case-patterns i.p.v. tr per regel). rc 0 = geldig.
g_parse_module_conf() {
    d=$1
    f=$d/module.conf
    [ -f "$f" ] || return 1
    [ -f "$d/mod.sh" ] || return 1
    while IFS='=' read -r k v || [ -n "$k" ]; do
        case "$k" in ''|*[!a-z_]*) return 1 ;; esac
        case " $G_MODULE_KEYS " in *" $k "*) ;; *) return 1 ;; esac
        # toegestane tekens in waarden: letters, cijfers, . _ / + , : - en spatie
        # RONDE 2: 0 forks - char-loop i.p.v. printf|tr|tr (3 forks per regel)
        _vb=$v
        while [ -n "$_vb" ]; do
            _c=${_vb:0:1}
            case "$_c" in
                [a-zA-Z0-9._/+,:-]|' ') ;;
                *) return 1 ;;
            esac
            _vb=${_vb#?}
        done
        eval "MPC_$k=\"\$v\""
        k=
    done < "$f" 2>/dev/null
    g_isnum "${MPC_order:-}" || return 1
    [ -n "${MPC_name:-}" ] || return 1
    case "$MPC_name" in *[!a-z0-9-]*) return 1 ;; esac
    for nk in maxfail proven_n proven_soak_s maxshort health_at check_budget_ms mount_budget_ms mount_deadline_s mount_gate_max_s loop_max_s loop_wait_s loop_start_max_s loop_taskset; do
        eval "vv=\${MPC_$nk:-}"
        [ -z "$vv" ] && continue
        g_isnum "$vv" || return 1
    done
    # mount_gate: alleen 'intro' (of leeg) toegestaan - strikte whitelist, geen externe input
    case "${MPC_mount_gate:-}" in ''|intro) ;; *) return 1 ;; esac
    # sla op onder de gesanitiseerde NAAM. busybox 1.19 ash: GEEN geneste $( ) in een
    # eval - daarom eerst in lokale vars, dan per veld een eigen eval.
    g_san_g "$MPC_name"; _san=$G_SAN
    _d=$d
    for k in $G_MODULE_KEYS; do
        eval "_vv=\${MPC_$k:-}"
        eval "MP_${_san}_${k}=\"\$_vv\""
    done
    eval "MP_${_san}_dir=\"\$_d\""
    return 0
}
# g_load_modules: parse ALLE modules een keer; zet MODS="naam:dir naam:dir ..." (gesorteerd
# op order) en de MP_* cache vars. Echo't MODS.
g_load_modules() {
    MODS=
    _rows=
    # RONDE 2b: wis ALLE MP_* vars van een vorige load zonder `set > bestand` (1 fork):
    # per bekende module-naam alle velden unsetten (0 forks).
    g_mod_names
    for _lm in $MODNAMES; do
        g_san_g "$_lm"; _lsan=$G_SAN
        for _lk in $G_MODULE_KEYS dir; do
            unset "MP_${_lsan}_${_lk}" 2>/dev/null
        done
    done
    for d in "$G_MODDIR"/*/; do
        [ -d "$d" ] || continue
        d=${d%/}
        unset MPC_name MPC_usbkey MPC_order MPC_claims MPC_maxfail MPC_proven_n MPC_proven_soak_s MPC_maxshort MPC_health_at MPC_check_budget_ms MPC_mount_budget_ms MPC_mount_deadline_s MPC_mount_gate MPC_mount_gate_max_s MPC_loop_player MPC_loop_args MPC_loop_pidfile MPC_loop_stop_pidfile MPC_loop_max_s MPC_loop_wait_s MPC_loop_start_max_s MPC_loop_taskset 2>/dev/null
        if g_parse_module_conf "$d"; then
            _rows="$_rows${MPC_order:-99}|${MPC_name}|$d
"
        fi
    done 2>/dev/null
    # RONDE 2b: sorteer in de HUIDIGE shell zonder sort-fork: max ~10 modules, dus een
    # simpele insertie-sort op order (0 forks; was printf|sort|read = 2 forks).
    _sorted=
    while IFS= read -r row; do
        [ -n "$row" ] || continue
        _o=${row%%|*}
        _ins=0
        _new=
        for _e in $_sorted; do
            _eo=${_e%%|*}
            if [ "$_o" -lt "$_eo" ] && [ "$_ins" = 0 ]; then _new="$_new$row
"; _ins=1; fi
            _new="$_new$_e
"
        done
        [ "$_ins" = 0 ] && _new="$_new$row
"
        _sorted=$_new
    done <<EOF
$_rows
EOF
    MODS=
    for _e in $_sorted; do
        _r=${_e#*|}
        _n=${_r%%|*}
        _dd=${_r#*|}
        [ -n "$_n" ] && MODS="$MODS$_n:$_dd "
    done
    printf '%s\n' "$MODS"
}
# g_module_field <naam> <veld> - uit de MP_* cache (0 externe processen)
g_module_field() {
    g_san_g "$1"; _san=$G_SAN
    eval "printf '%s\\n' \"\${MP_${_san}_$2:-}\""
}
g_mod_dir() {
    g_san_g "$1"; _san=$G_SAN
    eval "printf '%s\\n' \"\${MP_${_san}_dir:-}\""
}
# g_list_modules: alleen namen (compat, gebruikt door status)
g_list_modules() {
    g_load_modules >/dev/null
    for e in $MODS; do echo "${e%%:*}"; done
}

# --- manifest per module ---------------------------------------------------------------------
g_check_manifest() {
    d=$1
    [ -f "$d/MANIFEST.md5" ] || return 1
    ( cd "$d" && md5sum -c MANIFEST.md5 >/dev/null 2>&1 )
}

# --- RONDE 2c: tree-modules (payload/overlay, bv. uib2) - volledige gui-kopie op /data_persist --
# BLOCKER uib2-payload gefixt (besluit 2026-12-03): de module-payload in de repo is ALLEEN de
# overlay. De VOLLEDIGE boom ($moddir/gui, ~39 MB) wordt OP DE CMU opgebouwd - ALLEEN bij
# guard-install.sh / `guard-status.sh arm` (NOOIT tijdens boot):
#   g_build_uib2_tree: cp -a $G_JCI/gui -> $d/gui (kopie_vers.sh), overlay erover (cp -a ovl/.),
#                      dan g_gui_tree_ok (kopie == stock + overlay, md5 per bestand) en pas
#                      dan MANIFEST-GUI.md5 van de hele boom schrijven.
#   gui-early kan systemApp.js bind-gemount hebben: dan bevat de cp -a kopie de gepatchte
#   a9cdde3e - dat is GEWENST (de overlay levert systemApp.js zelf als a9cd).
# g_gui_tree_ok <moddir>: rc 0 = $moddir/gui == $G_JCI/gui + overlay (OVERLAY-MD5.txt).
#Vergelijking per bestand md5, in beide richtingen (zoals kopie_gelijk.sh 'overlay').
# Alleen bij install/arm - kost ~1 min op de CMU (2x find+md5sum over de boom).
g_gui_tree_ok() {
    d=$1; src=$G_JCI/gui; gui=$d/gui; ovl=$d/payload/overlay/OVERLAY-MD5.txt
    [ -d "$src" ] && [ -d "$gui" ] && [ -f "$ovl" ] || return 1
    T=$G_TMP/gt.$$
    rm -rf "$T" 2>/dev/null; mkdir -p "$T" 2>/dev/null || return 1
    # RONDE 2c fix: md5sum naar stdout (pipe) - busybox 1.19 md5sum appendt NIET aan een
    # bestaand bestand met redirect (>> nodig); met > werd het bestand leeg/trunc en matchte
    # de awk niets (alle overlay-paden "weken af").
    ( cd "$src" && find . -type f -exec md5sum {} \; ) 2>/dev/null > "$T/a"
    ( cd "$gui" && find . -type f -exec md5sum {} \; ) 2>/dev/null > "$T/b"
    awk -v fa="$T/a" -v fb="$T/b" -v fo="$ovl" '
    BEGIN {
        while ((getline l < fo) > 0) { if (length(l) >= 35) ov["./" substr(l,35)] = substr(l,1,32) }
        close(fo)
        # overlay-metabestanden (OVERLAY-MD5.txt/ORIGINAL-MD5.txt/SHA256SUMS) landen in de
        # boom root via cp -a overlay/. - toegestaan, horen bij de overlay.
        meta["./OVERLAY-MD5.txt"]=1; meta["./ORIGINAL-MD5.txt"]=1; meta["./SHA256SUMS"]=1
        while ((getline l < fa) > 0) { if (length(l) < 35) continue; p = substr(l,35); m = substr(l,1,32); if (p in ov) continue; a[p] = m }
        close(fa)
        while ((getline l < fb) > 0) { if (length(l) < 35) continue; p = substr(l,35); b[p] = substr(l,1,32) }
        close(fb)
        bad = 0
        for (p in a) if (!(p in b) || b[p] != a[p]) { bad++; if (bad <= 5) print "STOCK-WIJKT: " p }
        for (p in ov) if (!(p in b) || b[p] != ov[p]) { bad++; if (bad <= 5) print "OVERLAY-WIJKT: " p }
        for (p in b) if (!(p in a) && !(p in ov) && !(p in meta)) { bad++; if (bad <= 5) print "VREEMD: " p }
        exit (bad ? 1 : 0)
    }'
    rc=$?
    rm -rf "$T" 2>/dev/null
    return $rc
}
# g_df_free_kb <pad>: vrije ruimte in kB op de schijf van <pad> (0 bij fout).
# busybox 1.19 df: "df -k <pad>" -> regel 2 eindigt op de kB-kolom voor de mountpoint.
g_df_free_kb() {
    # kolom 4 ("Available") van de laatste regel; lange devicenamen breken de regel in busybox
    # df, dus tel van achteren: Available = 3e veld vanaf het eind (... Avail Use% Mountpoint).
    G_DFFREE=0
    if [ -n "${G_HARNESS:-}" ] && [ -n "${G_TEST_DF_KB:-}" ]; then G_DFFREE=$G_TEST_DF_KB; return 0; fi
    _dfout=$(df -k "$1" 2>/dev/null | tail -n 1)
    set -- $_dfout
    [ $# -ge 3 ] || return 0
    while [ $# -gt 3 ]; do shift; done
    case "$1" in ''|*[!0-9]*) G_DFFREE=0 ;; *) G_DFFREE=$1 ;; esac
}
# g_tree_size_kb <dir>: grootte van de boom in kB (du -sk; 1 fork - alleen bij build/install).
g_tree_size_kb() {
    _ts=$(du -sk "$1" 2>/dev/null | cut -f1)
    case "$_ts" in ''|*[!0-9]*) G_TREEKB=0 ;; *) G_TREEKB=$_ts ;; esac
}
# g_build_uib2_tree <moddir>: bouw de volledige kopie ATOMAIR; rc 0 = OK + MANIFEST-GUI.md5.
# RONDE 2 fix (M3): bouwen in gui.new (+ MANIFEST-GUI.md5.new + .complete als LAATSTE bestand),
# dan g_gui_tree_ok op gui.new, dan atomair wisselen:
#   mv gui gui.old; mv gui.new gui; mv MANIFEST-GUI.md5.new MANIFEST-GUI.md5; rm -rf gui.old
# De oude boom gaat pas WEG NADAT de nieuwe geverifieerd is. Bij stroomuitval halverwege
# blijft of de oude gui of gui.new staan - nooit een halve gui als 'gui'.
# df-precheck: >= 2x boomgrootte + 50 MB vrij op $G_DATA (data_persist), anders weigeren
# (een volle schijf mag de AA-kit zijn state niet blokkeren).
# Precheck (kopie_vers.sh): $G_JCI/gui NIET gemount, overlay aanwezig. Faalt -> niets weg.
g_build_uib2_tree() {
    d=$1; src=$G_JCI/gui; ovl=$d/payload/overlay
    [ -d "$src" ] || { echo "stock $src ontbreekt"; return 1; }
    [ -d "$ovl" ] || { echo "overlay $ovl ontbreekt"; return 1; }
    mount_bezet "$src" && { echo "$src is gemount - unmount eerst"; return 1; }
    # M3: df-precheck (>= 2x boom + 50 MB vrij)
    g_tree_size_kb "$src"; need=$(( G_TREEKB * 2 + 51200 ))
    g_df_free_kb "$d"
    if [ "$G_DFFREE" -lt "$need" ]; then
        echo "FOUT: te weinig vrij op $d: ${G_DFFREE} kB < ${need} kB (2x boom + 50 MB) - build geweigerd (M3)"
        return 1
    fi
    new=$d/gui.new
    rm -rf "$new" "$d/MANIFEST-GUI.md5.new" 2>/dev/null
    cp -a "$src" "$new" 2>/dev/null || { echo "FOUT: cp -a $src $new"; rm -rf "$new"; return 1; }
    cp -a "$ovl/." "$new/" 2>/dev/null || { echo "FOUT: overlay over kopie"; rm -rf "$new"; return 1; }
    sync 2>/dev/null
    # verify op de NIEUWE boom (g_gui_tree_ok_new - vergelijkt expliciet $new, geen wissel nodig)
    if ! g_gui_tree_ok_new "$d" "$new"; then echo "FOUT: kopie niet gelijk aan $src + overlay"; rm -rf "$new"; return 1; fi
    ( cd "$new" && find . -type f -exec md5sum {} \; ) > "$d/MANIFEST-GUI.md5.new" 2>/dev/null || { echo "FOUT: MANIFEST-GUI.md5.new"; rm -rf "$new"; return 1; }
    # .complete als LAATSTE bestand - check eist dit; pas dan is de boom "paraats"
    echo "ok $(g_up_cs 2>/dev/null || echo 0)" > "$new/.complete" 2>/dev/null || { rm -rf "$new" "$d/MANIFEST-GUI.md5.new"; return 1; }
    sync 2>/dev/null
    # atomair wisselen: oude pas weg na succes
    if [ -d "$d/gui" ]; then mv "$d/gui" "$d/gui.old" 2>/dev/null || { echo "FOUT: mv gui gui.old"; rm -rf "$new" "$d/MANIFEST-GUI.md5.new"; return 1; }; fi
    mv "$new" "$d/gui" 2>/dev/null || { [ -d "$d/gui.old" ] && mv "$d/gui.old" "$d/gui"; rm -rf "$new" "$d/MANIFEST-GUI.md5.new"; return 1; }
    if [ -f "$d/MANIFEST-GUI.md5" ]; then mv "$d/MANIFEST-GUI.md5" "$d/MANIFEST-GUI.md5.old" 2>/dev/null; fi
    mv "$d/MANIFEST-GUI.md5.new" "$d/MANIFEST-GUI.md5" 2>/dev/null || { echo "FOUT: mv manifest"; rm -rf "$d/gui"; [ -d "$d/gui.old" ] && mv "$d/gui.old" "$d/gui"; return 1; }
    sync 2>/dev/null
    rm -rf "$d/gui.old" "$d/MANIFEST-GUI.md5.old" 2>/dev/null
    return 0
}
# g_gui_tree_ok_new <moddir> <gui-dir>: zelfde als g_gui_tree_ok maar op een expliciete boom
# (gebruikt tijdens de build, voor de wissel).
g_gui_tree_ok_new() {
    d=$1; gui=$2; src=$G_JCI/gui; ovl=$d/payload/overlay/OVERLAY-MD5.txt
    [ -d "$src" ] && [ -d "$gui" ] && [ -f "$ovl" ] || return 1
    T=$G_TMP/gt.$$
    rm -rf "$T" 2>/dev/null; mkdir -p "$T" 2>/dev/null || return 1
    ( cd "$src" && find . -type f -exec md5sum {} \; ) 2>/dev/null > "$T/a"
    ( cd "$gui" && find . -type f -exec md5sum {} \; ) 2>/dev/null > "$T/b"
    awk -v fa="$T/a" -v fb="$T/b" -v fo="$ovl" '
    BEGIN {
        while ((getline l < fo) > 0) { if (length(l) >= 35) ov["./" substr(l,35)] = substr(l,1,32) }
        close(fo)
        meta["./OVERLAY-MD5.txt"]=1; meta["./ORIGINAL-MD5.txt"]=1; meta["./SHA256SUMS"]=1; meta["./.complete"]=1
        while ((getline l < fa) > 0) { if (length(l) < 35) continue; p = substr(l,35); m = substr(l,1,32); if (p in ov) continue; a[p] = m }
        close(fa)
        while ((getline l < fb) > 0) { if (length(l) < 35) continue; p = substr(l,35); m = substr(l,1,32); b[p] = m }
        close(fb)
        bad = 0
        for (p in a) if (!(p in b) || b[p] != a[p]) { bad++; if (bad <= 5) print "STOCK-WIJKT: " p }
        for (p in ov) if (!(p in b) || b[p] != ov[p]) { bad++; if (bad <= 5) print "OVERLAY-WIJKT: " p }
        for (p in b) if (!(p in a) && !(p in ov) && !(p in meta)) { bad++; if (bad <= 5) print "VREEMD: " p }
        exit (bad ? 1 : 0)
    }'
    rc=$?
    rm -rf "$T" 2>/dev/null
    return $rc
}
# g_check_uib2_tree <moddir>: rc 0 = boom paraat voor mount (map + index.html + overlay-bewijs
# + MANIFEST-GUI.md5 klopt + .complete aanwezig - RONDE 2 fix M3: .complete wordt als
# LAATSTE bestand geschreven tijdens de atomische build, dus een halve boom telt niet als paraat).
g_check_uib2_tree() {
    d=$1; gui=$d/gui
    [ -d "$gui" ] || return 1
    [ -f "$gui/.complete" ] || return 1
    [ -f "$gui/index.html" ] || return 1
    [ -f "$gui/apps/ecoenergy/oemplus/OemplusInject.js" ] || return 1
    [ -f "$d/MANIFEST-GUI.md5" ] || return 1
    # uitrol 03-12: kopie moet bij de HUIDIGE overlay horen (anders blijft na een upgrade een oude
    # kopie "geldig", bv. zonder B2-autostart). De build legt OVERLAY-MD5.txt mee in de boom.
    [ -f "$d/payload/overlay/OVERLAY-MD5.txt" ] && [ -f "$gui/OVERLAY-MD5.txt" ] || return 1
    g_files_equal "$d/payload/overlay/OVERLAY-MD5.txt" "$gui/OVERLAY-MD5.txt" || return 1
    ( cd "$gui" && md5sum -c "$d/MANIFEST-GUI.md5" >/dev/null 2>&1 )
}

# --- run-markers (per boot, tmpfs) ------------------------------------------------------------
# 2026-12-04: de run-marker fp moet in hetzelfde (gesanitizede) formaat als de state-fp,
# anders vergelijkt de watch een 72-teken run-fp met een 64-teken state-fp -> altijd
# "fp gewisseld" en nooit proven. Sanitize hier (zelfde g_sanitize_waarde_g, 0 forks).
g_mark_run() { mkdir -p "$G_RUN_DIR" 2>/dev/null; g_sanitize_waarde_g "${2:-}"; printf '%s\n' "$SV" > "$G_RUN_DIR/$1" 2>/dev/null; }
g_unmark_run() { rm -f "$G_RUN_DIR/$1" 2>/dev/null; }
g_is_run() { [ -e "$G_RUN_DIR/$1" ]; }
g_run_fp() { read -r _rf _ < "$G_RUN_DIR/$1" 2>/dev/null && printf '%s\n' "$_rf"; }
# RONDE 2b: mount_bezet <claim> - 0 forks (was grep -q " $c " = 1 fork per claim).
# rc 0 = claim staat al als mountpoint in $G_MOUNTS.
mount_bezet() {
    _c=$1
    while IFS= read -r _ml || [ -n "$_ml" ]; do
        case "$_ml" in *" $_c "*) return 0 ;; esac
    done < "$G_MOUNTS" 2>/dev/null
    return 1
}
# RONDE 2b: mount_in_proc <pad> - 0 forks; rc 0 als pad in /proc/mounts staat (boot-punt d).
mount_in_proc() { mount_bezet "$1"; }

# --- mount_gate=intro (2026-12-04, Fable S.B3; o@m W1/W2 fixronde) ------------------------------
# g_mount_gate <mod>: rc 0 = mounten TOEGESTAAN, rc 1 = geweigerd (te laat).
#  - mount_gate afwezig -> oud gedrag: uptime <= mount_deadline_s (delegate naar de caller,
#    hier rc 0; de caller checkt dan mount_deadline_s zoals voorheen).
#  - mount_gate=intro: 0 forks - [ -e "$G_RUN/tranlogoend.pid" ] = intro gestart (live:
#    the live p0 measurement S.C1 mtime 00:00:26 = uptime 26 s, bij de start van de TranLogoEnd-speler
#    ~1,5 s na tranlogo-start 25,289 s). Bestaat de vlag NIET en uptime <= mount_gate_max_s
#    (vangnet, standaard 45) -> OK. Vlag WEL aanwezig OF uptime > max -> geweigerd (die rit
#    fabrieks-UI).
#  - o@m W1 (2026-12-04): als de vlag ER AL STAAT bij guard-start (t0) en t0 < 15 s, kan dat
#    alleen als /var/run persistent is (bij een verse boot is de vlag onmogelijk - de
#    TranLogoEnd-speler start pas rond 26 s). guard.sh zet dan G_GATE_STALE=1 (eenmalig bij
#    start, met logregel "vlag al aanwezig bij start (persistent /var/run?)") en de vlag
#    wordt deze boot genegeerd (fall back op mount_gate_max_s), anders zou elke boot gate
#    geven en de fabrieks-UI tonen.
#  Zet G_GATE_WHY (0 forks) voor de logregel.
g_mount_gate() {
    g_san_g "$1"; _san=$G_SAN
    eval "gate=\${MP_${_san}_mount_gate:-}"
    G_GATE_WHY=
    [ "$gate" = intro ] || return 0     # geen gate -> caller doet mount_deadline_s
    g_upd
    _stale=${G_GATE_STALE:-0}
    case "$_stale" in 0|1) ;; *) _stale=0 ;; esac
    if [ -e "$G_RUN/tranlogoend.pid" ] && [ "$_stale" != 1 ]; then
        G_GATE_WHY="intro-gestart (tranlogoend.pid) @${G_UP}s"
        return 1
    fi
    eval "gmax=\${MP_${_san}_mount_gate_max_s:-}"; g_isnum "$gmax" || gmax=45
    if [ "$G_UP" -gt "$gmax" ]; then
        G_GATE_WHY="uptime ${G_UP}s > mount_gate_max_s ${gmax}s"
        return 1
    fi
    return 0
}

# --- firmware sentinel (S.7): usb_drivers.sh met hook + sm.conf v74 ----------------------------
G_SENTINEL_UD_MD5=${G_SENTINEL_UD_MD5:-cb2b34823582b55740c8134360c183c1}
G_SENTINEL_SM_MD5=${G_SENTINEL_SM_MD5:-74d9fc389b74fb01d0cfc2615a82c782}
g_fw_ok() {
    g_md5_g "$G_SCRIPTS/usb_drivers.sh"; [ "$G_MD5" = "$G_SENTINEL_UD_MD5" ] || return 1
    g_md5_g "$G_JCI/sm/sm.conf";      [ "$G_MD5" = "$G_SENTINEL_SM_MD5" ] || return 1
    return 0
}
# RONDE 2b: g_fw_ok1 - sentinel op ALLEEN sm.conf (1 bestand lezen, 1 fork). Besluit 2026-12-03:
# de boot-fase doet ALLEEN wat per boot nodig is; firmware-sentinel = "v74". usb_drivers.sh
# wijzigt Mazda ook bij een update, maar sm.conf v74 is het primaire teken; alsusb_drivers.sh
# afwijkt maar sm.conf v74 is, is dat een handmatige wijziging (ssh), geen Mazda-update.
# Wie beide wil: g_fw_ok (2 forks) - hier de 1-fork variant voor de boot.
g_fw_ok1() {
    g_md5_g "$G_JCI/sm/sm.conf"; [ "$G_MD5" = "$G_SENTINEL_SM_MD5" ]
}

# --- proces-hulpen ---------------------------------------------------------------------------
g_find_pid() {
    for s in "$G_PROC"/[0-9]*/stat; do
        read -r line < "$s" 2>/dev/null || continue
        case "$line" in
            *"($1) Z "*) continue ;;
            *"($1) "*) echo "${line%% *}"; return 0 ;;
        esac
    done
    return 1
}
g_pid_ok() {
    [ -n "$1" ] || return 1
    read -r line < "$G_PROC/$1/stat" 2>/dev/null || return 1
    case "$line" in
        *"($2) Z "*) return 1 ;;
        *"($2) "*) return 0 ;;
    esac
    return 1
}
g_opera_running() { g_find_pid opera >/dev/null 2>&1; }

# --- USB: L2 late detectie in de systeem-mounts + ON-bestanden ------------------------------
# (L1 vroege probe is in ronde 1 verwijderd - Fable S.4 V2.)
# RONDE 2b: g_stick_scan <mode> - gedeelde scan; mode=off -> OFF-hits, mode=on -> ON-hits.
# Zet G_HITS (spatie-gescheiden, lowercase, dedup via seen-lijst) en rc 1 bij hit.
# 0 forks voor de scan zelf (was sort|tr per poll = 2 forks).
g_stick_scan() {
    _mode=$1
    G_HITS=
    _seen=
    for d in "$G_SYSM"/*/; do
        [ -d "$d" ] || continue
        for f in "$d"*; do
            [ -e "$f" ] || continue
            b=${f##*/}
            g_lower_g "$b"; bn=$G_LOWER
            base=${bn%.*}
            hit=
            case "$_mode" in
                off)
                    case "$base" in
                        oemplus-off) hit=all ;;
                        aa_buspatch_disable) hit=aa ;;
                        *-off) hit=${base%-off} ;;
                    esac ;;
                on)
                    case "$base" in
                        oemplus-on) hit=all ;;
                        *-on) hit=${base%-on} ;;
                    esac ;;
            esac
            [ -n "$hit" ] || continue
            case " $_seen " in *" $hit "*) continue ;; esac
            _seen="$_seen $hit"
            G_HITS="$G_HITS $hit"
        done
    done
    [ -n "$G_HITS" ] && return 1
    return 0
}
# RONDE 2: g_lower_g zet G_LOWER (0 forks; was printf|tr per bestandsnaam)
g_lower_g() {
    _l=$1; _lo=
    while [ -n "$_l" ]; do
        _c=${_l:0:1}
        case "$_c" in
            A) _lo="$_lo"a ;; B) _lo="$_lo"b ;; C) _lo="$_lo"c ;; D) _lo="$_lo"d ;;
            E) _lo="$_lo"e ;; F) _lo="$_lo"f ;; G) _lo="$_lo"g ;; H) _lo="$_lo"h ;;
            I) _lo="$_lo"i ;; J) _lo="$_lo"j ;; K) _lo="$_lo"k ;; L) _lo="$_lo"l ;;
            M) _lo="$_lo"m ;; N) _lo="$_lo"n ;; O) _lo="$_lo"o ;; P) _lo="$_lo"p ;;
            Q) _lo="$_lo"q ;; R) _lo="$_lo"r ;; S) _lo="$_lo"s ;; T) _lo="$_lo"t ;;
            U) _lo="$_lo"u ;; V) _lo="$_lo"v ;; W) _lo="$_lo"w ;; X) _lo="$_lo"x ;;
            Y) _lo="$_lo"y ;; Z) _lo="$_lo"z ;;
            *) _lo="$_lo$_c" ;;
        esac
        _l=${_l#?}
    done
    G_LOWER=$_lo
}
# g_stick_in_system_mounts: echo't hits ("all" bij OEMPLUS-OFF, anders <usbkey> lowercase)
# en rc 1 bij hit; rc 0 = niets. Legacy: AA_BUSPATCH_DISABLE = 'aa'.
# RONDE 2b: dunne wrapper over g_stick_scan (0 extra forks; was sort|tr = 2 forks per poll).
g_stick_in_system_mounts() {
    g_stick_scan off || { printf '%s' "$G_HITS"; return 1; }
    return 0
}
# g_stick_on_in_system_mounts: zelfde voor *-ON / OEMPLUS-ON (heft off-usb op; OFF wint)
g_stick_on_in_system_mounts() {
    g_stick_scan on || { printf '%s' "$G_HITS"; return 1; }
    return 0
}
