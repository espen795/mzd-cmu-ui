#!/bin/sh
# mod.sh - module splashloop (eigen opstartlus K3 via splashplayer, Fable R1 "lus-wissel").
# Ontwerp: the splash-loop/boot-timing analysis S.A (R1, gates P0-P4).
# Live bron: the live p0 measurement (C1-C4) + the live logo timing:
#   - init_cmu r.182 start de fabriekslus als:
#       taskset 2 /usr/bin/splashplayer -l -t NEWLOOPLOGO_SURFACE -z 1700 -p /var/run/newlooplogo.pid /jci/resources/newLoopLogo.ivf &
#     (C3 strings /sbin/init_cmu). Eerste frame 5,84 s; dmesg "splashplayer show first frame".
#   - splashplayer opties (C4 strings /usr/bin/splashplayer):
#       -p <pidfile> create pid file / -l loop / -t <title> surface
#   - MMUI stopt de lus via `kill -TERM $(cat /var/run/newlooplogo.pid)` (C2 strings libjciuiasystem.so,
#     "uiaSystem_Stop_NewLoopLogo" -> "Stop NewLoopLogo Animation."); pid-bestand blijft staan (A-8).
#   - XDG_RUNTIME_DIR=/tmp is nodig (live gebleken, Wayland+EGL init).
# R1: start EIGEN speler met zelfde surface/z/pid-bestand (MMUI treft dan onze speler, F1),
#     bron = payload LoopK3.ivf op /data_persist (RAM-only; geen rootfs-schrijfactie; reboot = fabriek).
#     Daarna de fabriekslus stoppen - pas NA eigen eerste frame (wacht max loop_wait_s), anders zwart (F2/F6).
# Vangnet (hard): watch_loop stopt eigen speler bij uptime >= loop_max_s (60) OF zodra
#     /var/run/tranlogoend.pid bestaat (intro gestart, live mtime 00:00:26 = uptime 26 s -
#     the live p0 measurement S.C1; dan is de GUI-overgang bezig en moet de lus weg, z=1700 ligt anders
#     boven TRANLOGO_SURFACE z=700 en boven Opera). tranlogoend.pid = zachte overgang (NATGUICTRL
#     "Hiding Newlooplogo surface..." is de normale fade-out), loop_max_s = harde bovengrens (F1).
# Alles async (setsid &): de boot wordt NOOIT geblokkeerd door deze module.
# Faalt ALTIJD open: ontbrekende/kapotte payload of geen speler = niets starten, fabriekslus blijft.
# Paden als variabele zodat het bb119-harnas ze kan omleiden.
AA_M=${AA_M:-/data_persist/oemplus/guard/modules/splashloop}
TMPD=${TMPD:-/tmp/splashloop}
PROC=${PROC:-/proc}
UPTIME=${UPTIME:-/proc/uptime}
RUN=${RUN:-/var/run}
MOUNTS=${MOUNTS:-/proc/mounts}
G_LOG=${G_LOG:-}
MODNAME=${MODNAME:-splashloop}
SH=${SH:-/bin/sh}
PAYLOAD=${PAYLOAD:-LoopK3.ivf}
HEALTHY_AT=180
MD5SUM=${MD5SUM:-md5sum}

# --- module.conf lezen (eigen parse, 0 forks; defaults = waarden uit de live meting) ------------
# # TODO-P0: loop_args/pidfile/z/surface zijn overgenomen uit strings /sbin/init_cmu (C3, r.182) en
# # strings libjciuiasystem.so (C2: kill -TERM $(cat /var/run/newlooplogo.pid)). Live te bevestigen:
# #   ssh cmu@<CMU_IP> -p 2222 'strings /sbin/init_cmu | grep splashplayer'   (C-3, the live p0 measurement)
# #   ssh cmu@<CMU_IP> -p 2222 'ps | grep splashplayer'  direct na boot        (C-1: welke argsdraait de fabriekslus echt)
# #   P1-proef (Fable S.A5): handmatig starten met deze args + schermwissel -> beeld over UI?
LOOP_PLAYER=/usr/bin/splashplayer
LOOP_ARGS='-l -t NEWLOOPLOGO_SURFACE -z 1700 -p /var/run/newlooplogo.pid'
LOOP_PIDFILE=/var/run/newlooplogo.pid
LOOP_STOP_PIDFILE=/var/run/tranlogoend.pid
LOOP_MAX_S=60
LOOP_WAIT_S=2
LOOP_START_MAX_S=20
LOOP_TASKSET=2
while IFS='=' read -r k v || [ -n "$k" ]; do
    case "$k" in
        loop_player)        LOOP_PLAYER=$v ;;
        loop_args)          LOOP_ARGS=$v ;;
        loop_pidfile)       LOOP_PIDFILE=$v ;;
        loop_stop_pidfile)  LOOP_STOP_PIDFILE=$v ;;
        loop_max_s)         LOOP_MAX_S=$v ;;
        loop_wait_s)        LOOP_WAIT_S=$v ;;
        loop_start_max_s)   LOOP_START_MAX_S=$v ;;
        loop_taskset)       LOOP_TASKSET=$v ;;
    esac
    k=
done < "$AA_M/module.conf" 2>/dev/null
# pid-paden vertalen naar $RUN (harnas: G_RUN=/run; CMU: /var/run - idem)
_pf=${LOOP_PIDFILE#/var/run/};      LOOP_PIDF=$RUN/$_pf
_sf=${LOOP_STOP_PIDFILE#/var/run/}; LOOP_STOPF=$RUN/$_sf
# idem voor het -p argument BINNEN loop_args: de speler krijgt het vertaalde pad
# (CMU: /var/run/... = identiek aan fabriek; harnas: /run/...)
case "$LOOP_ARGS" in
  *"-p "*)
    _na=; _skip=0
    for _a in $LOOP_ARGS; do
        if [ "$_skip" = 1 ]; then _skip=0; continue; fi
        if [ "$_a" = -p ]; then _na="$_na -p $LOOP_PIDF"; _skip=1; continue; fi
        _na="$_na $_a"
    done
    LOOP_ARGS=${_na# }
    ;;
esac

upg() { read -r u _ < "$UPTIME" 2>/dev/null; _UP=${u%%.*}; }
mlog() { upg; printf '[%s] [%s] %s\n' "${_UP:-0}" "$MODNAME" "$*" >> "${G_LOG:-$AA_M/mod.log}" 2>/dev/null; }
size_of() { SIZEV=$(stat -c %s "$1" 2>/dev/null) || SIZEV=; }
# ivf_header_ok <bestand>: zelfde header-check als splash (DKIF/VP80/800x480), maar fps/frames
# (bytes 17-24) zijn VRIJ - LoopK3 is een lange lus (~44 s @24 fps), niet de 5 s fabrieksvideo.
ivf_header_ok() {
    _f=$1
    [ -f "$_f" ] || return 1
    _h=$(dd if="$_f" bs=1 count=16 2>/dev/null | od -A n -t u1 2>/dev/null)
    set -- $_h
    [ $# -ge 16 ] || return 1
    [ "$1" = 68 ] && [ "$2" = 75 ] && [ "$3" = 73 ] && [ "$4" = 70 ] || return 1   # DKIF
    [ "$9" = 86 ] && [ "${10}" = 80 ] && [ "${11}" = 56 ] && [ "${12}" = 48 ] || return 1 # VP80
    _w=$(( ${13} + ${14} * 256 )); _hgt=$(( ${15} + ${16} * 256 ))
    [ "$_w" = 800 ] && [ "$_hgt" = 480 ] || return 1
    return 0
}
payload_ok() { [ -f "$AA_M/payload/$PAYLOAD" ] && ivf_header_ok "$AA_M/payload/$PAYLOAD"; }
# pid_alive <pid>: 0 forks; leeft (en is geen zombie)
pid_alive() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    read -r line < "$PROC/$1/stat" 2>/dev/null || return 1
    case "$line" in *") Z "*) return 1 ;; esac
    return 0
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
# start_bg <cmd...>: losgekoppeld (setsid als applet er is, bb1.19 heeft setsid)
start_bg() {
    if type setsid >/dev/null 2>&1; then
        setsid "$@" </dev/null >>"$TMPD/bg.out" 2>&1 &
    else
        "$@" </dev/null >>"$TMPD/bg.out" 2>&1 &
    fi
}
# my_pid: pid van onze eigen speler uit het pid-bestand
my_pid() { MYPID=; [ -f "$LOOP_PIDF" ] && { read -r MYPID _ < "$LOOP_PIDF" 2>/dev/null; }; }

FASE=${1:-check}
T_ARG=${2:-}
upg

case "$FASE" in
check)
    # alleen lezen: payload aanwezig + IVF-header OK; speler uitvoerbaar.
    payload_ok || { mlog "check: payload $PAYLOAD ongeldig/afwezig -> skip"; exit 1; }
    [ -x "$LOOP_PLAYER" ] || { mlog "check: speler $LOOP_PLAYER niet uitvoerbaar -> skip"; exit 1; }
    mlog "check OK (payload $PAYLOAD, args: $LOOP_ARGS)"
    exit 0
    ;;
mount)
    # F4: niet wisselen in het venster 22-29 s (3 VPU-instanties tegelijk) - start alleen <= 20 s
    upg
    [ "$_UP" -le "$LOOP_START_MAX_S" ] || { mlog "mount: uptime ${_UP}s > loop_start_max_s $LOOP_START_MAX_S -> skip (fabriekslus blijft)"; exit 1; }
    payload_ok || { mlog "mount: payload ongeldig/afwezig -> stock"; exit 1; }
    [ -x "$LOOP_PLAYER" ] || { mlog "mount: speler niet uitvoerbaar -> stock"; exit 1; }
    mkdir -p "$TMPD" 2>/dev/null
    # OEM pid lezen VOOR eigen start: onze speler schrijft hetzelfde pid-bestand (F1: MMUI
    # stopt via dit bestand onze speler) en overschrijft damit de OEM-pid. Bewaar de OEM-pid in
    # een bestand (niet alleen in een var): de speler start async en kan het pid-bestand al
    # overschrijven voor we de kill doen.
    oem_pid=
    [ -f "$LOOP_PIDF" ] && { read -r oem_pid _ < "$LOOP_PIDF" 2>/dev/null; }
    echo "$oem_pid" > "$TMPD/oem.pid" 2>/dev/null
    # XDG_RUNTIME_DIR=/tmp is nodig (live: Wayland+EGL init faalt zonder)
    XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/tmp}; export XDG_RUNTIME_DIR
    # eigen speler starten - zelfde surface/z/pid-bestand als fabriek (F5: camera wint via
    # dezelfde ShowCamera-logica; P3 is de harde gate)
    # # TODO-P0: taskset 2 uit init_cmu (C3 r.182); als taskset ontbreekt -> direct starten.
    # # Live te bevestigen: C-1 `ps | grep splashplayer` (echte args van de fabriekslus).
    if [ "$LOOP_TASKSET" -gt 0 ] && type taskset >/dev/null 2>&1 && taskset "$LOOP_TASKSET" true 2>/dev/null; then
        start_bg taskset "$LOOP_TASKSET" "$LOOP_PLAYER" $LOOP_ARGS "$AA_M/payload/$PAYLOAD"
    else
        start_bg "$LOOP_PLAYER" $LOOP_ARGS "$AA_M/payload/$PAYLOAD"
    fi
    # wacht op eigen eerste frame, max loop_wait_s. Bewijs = pid-bestand WIJZIGD t.o.v. de OEM:
    # onze speler schrijft zijn eigen pid over het fabrieks-pid-bestand (zelfde -p). Een
    # numerieke pid die ANDERS is dan oem_pid = eigen speler gestart (F6-onderscheid).
    # HARNAS: de stub draait in een eigen pid-namespace, dus pid_alive van eigen pid kan niet;
    # het pid-bestand is daar het bewijs. Op de CMU telt additionally pid_alive.
    i=0; MYPIDV=
    while [ $i -lt "$LOOP_WAIT_S" ]; do
        my_pid
        case "$MYPID" in ''|*[!0-9]*) MYPID= ;; esac
        if [ -n "$MYPID" ] && [ "$MYPID" != "$oem_pid" ]; then
            MYPIDV=$MYPID
            if [ -z "${G_HARNESS:-}" ]; then pid_alive "$MYPID" || MYPIDV=; fi
            [ -n "$MYPIDV" ] && break
        fi
        if type usleep >/dev/null 2>&1; then usleep 200000 2>/dev/null; else sleep 1; fi
        i=$((i + 1))
    done
    [ -n "$MYPIDV" ] || { mlog "mount: eigen speler startte niet (pid-bestand onveranderd na ${LOOP_WAIT_S}s) -> fabriekslus blijft (F6)"; exit 1; }
    # eigen eerste frame staat: fabriekslus stoppen (F2: volgorde start-eerst, dan oude stoppen)
    if [ -n "$oem_pid" ] && [ "$oem_pid" != "$MYPIDV" ] && pid_alive "$oem_pid"; then
        kill -TERM "$oem_pid" 2>/dev/null; _krc=$?
        mlog "mount: fabriekslus gestopt pid=$oem_pid kill -TERM rc=$_krc (eigen pid=$MYPIDV)"
    else
        mlog "mount: geen levende fabriekslus pid ($oem_pid) - niets te stoppen (eigen pid=$MYPIDV)"
    fi
    rm -f "$TMPD/oem.pid" 2>/dev/null
    # hard vangnet als achtergrond: stopt eigen speler bij tranlogoend.pid of loop_max_s
    start_bg "$SH" "$AA_M/mod.sh" watch_loop
    echo $! > "$TMPD/watch.pid" 2>/dev/null
    mlog "mount OK: eigen speler pid=$MYPIDV args=[$LOOP_ARGS $AA_M/payload/$PAYLOAD] watch_loop=$!"
    exit 0
    ;;
verify)
    # pid-bestand bevat een numerieke pid (speler gestart; op de CMU additionally pid_alive -
    # in het harnas zit de stub in een andere pid-namespace, dus alleen het pid-bestand checken)
    my_pid
    case "$MYPID" in ''|*[!0-9]*) mlog "verify: geen pid in $LOOP_PIDF -> rc1"; exit 1 ;; esac
    if pid_alive "$MYPID"; then mlog "verify OK (pid=$MYPID leeft)"; exit 0; fi
    # harnas: pid niet in ons /fakeproc, maar pid-bestand is er -OUNT als OK (CMU checkt pid_alive wel)
    [ -n "${G_HARNESS:-}" ] && { mlog "verify OK (pid=$MYPID in pid-bestand; harnas: pid_alive overgeslagen)"; exit 0; }
    mlog "verify: pid=$MYPID leeft niet -> rc1"
    exit 1
    ;;
umount)
    # stop eigen speler + watch_loop (terug = fabriek: geen K3-lus)
    rc=0
    my_pid
    if pid_alive "$MYPID"; then
        kill -TERM "$MYPID" 2>/dev/null
        pid_alive "$MYPID" && { rc=2; mlog "umount: kill pid=$MYPID faalde"; }
    fi
    [ -f "$TMPD/watch.pid" ] && { read -r wp _ < "$TMPD/watch.pid" 2>/dev/null; kill -TERM "$wp" 2>/dev/null; rm -f "$TMPD/watch.pid"; }
    mlog "umount rc=$rc (speler pid=$MYPID)"
    exit $rc
    ;;
health)
    # gezond = Opera leeft na 180 s (zelfde criterium als splash/uiterm/uib2, besluit 2026-11-30
    # vraag 5). De lus kan Opera crashen (F3: dubbele surface-registratie) - dat vangt dit oordeel.
    t=$T_ARG; case "$t" in ''|*[!0-9]*) upg; t=$_UP ;; esac
    [ "$t" -ge "$HEALTHY_AT" ] || { mlog "health: t=$t < $HEALTHY_AT -> rc3"; exit 3; }
    if find_pidg opera; then
        mlog "health OK @${t}s (opera=$PIDV)"
        exit 0
    fi
    mlog "health FAIL @${t}s (opera=$PIDV)"
    exit 1
    ;;
fingerprint)
    # grootte-gebaseerd (geen md5 van de 1,1 MB ivf in het boot-budget - besluit 2026-12-03/04,
    # 30-boot-splash8a.txt). Geldig state-formaat [a-z0-9._+:-], <= 64 tekens.
    size_of "$AA_M/payload/$PAYLOAD"
    [ -n "$SIZEV" ] && { echo "loopk3:$SIZEV"; exit 0; }
    echo ""
    exit 0
    ;;
watch_loop)
    # hard vangnet (F1): stop eigen speler zodra de intro gestart is (tranlogoend.pid, live 26 s)
    # - dan is de GUI-overgang bezig en moet de z=1700-lus weg (zacht: NATGUICTRL fade-out) -
    # of uiterlijk bij uptime loop_max_s (harde bovengrens). Nooit de boot blokkeren: eigen proces.
    mkdir -p "$TMPD" 2>/dev/null
    n=0
    while :; do
        upg
        _why=
        if [ -e "$LOOP_STOPF" ]; then _why=tranlogoend
        elif [ "$_UP" -ge "$LOOP_MAX_S" ]; then _why=maxs
        fi
        if [ -n "$_why" ]; then
            my_pid
            _do_kill=1
            if [ -z "${G_HARNESS:-}" ]; then pid_alive "$MYPID" || _do_kill=0; fi
            if [ "$_do_kill" = 1 ] && [ -n "$MYPID" ]; then
                kill -TERM "$MYPID" 2>/dev/null; _krc=$?
                mlog "watch_loop: eigen speler pid=$MYPID gestopt ($_why) @${_UP}s kill rc=$_krc"
            else
                mlog "watch_loop: stop ($_why) @${_UP}s maar pid=$MYPID leeft niet (al gestopt door MMUI?)"
            fi
            break
        fi
        # harnas: begrensd aantal polls (anders 60 s echte wachttijd in de sandbox)
        if [ -n "${G_HARNESS:-}" ]; then
            n=$((n + 1)); [ "$n" -gt 5 ] && { mlog "watch_loop: harnas-poll-limiet bereikt @${_UP}s"; break; }
        fi
        if type usleep >/dev/null 2>&1; then usleep 500000 2>/dev/null; else sleep 1; fi
    done
    exit 0
    ;;
*)
    echo "mod.sh splashloop: onbekende fase '$FASE'" >&2
    exit 1
    ;;
esac
