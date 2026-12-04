#!/bin/sh
# mod.sh - module splash (eigen opstart-/uitzetvideo, bind-mount per .ivf-bestand).
# Ontwerp: the splash research doc S.5. sm.conf r.164/172: tranlogo start
# ~23 s (TranLogo.ivf), exitlogo bij uitzetten (ExitLogo.ivf); reset_board=no -> een kapotte
# video reset het board NIET (speler exit, MMUI ziet normale exit).
# Payload: payload/TranLogo.ivf + payload/ExitLogo.ivf (elk OPTIONEEL: alleen mounten wat
# aanwezig is en de IVF-header-check doorstaat). Mount = file-bind-mount over
# /jci/resources/<naam>.ivf (busybox 1.19 `mount -o bind` op een bestand; in het bb119-harnas
# gestest dat de mount-stub dit slikt). RAM-only; reboot = fabriek; unmount = fabriek.
# Faalt ALTIJD open (stock bij elke twijfel). Geen kit-wachttijd nodig: de splash is een los
# bestand dat de AA-kit niet raakt; de mount gebeurt in de gewone guard-volgorde (order=5,
# voor uib2 order=20) ruim voor de ~22,9 s deadline van tranlogo.
# Paden als variabele zodat het bb119-harnas ze kan omleiden.
AA_M=${AA_M:-/data_persist/oemplus/guard/modules/splash}
RES=${RES:-/jci/resources}                       # doelmap (stock ivf's)
TMPD=${TMPD:-/tmp/splash}
MOUNTS=${MOUNTS:-/proc/mounts}
PROC=${PROC:-/proc}
UPTIME=${UPTIME:-/proc/uptime}
G_LOG=${G_LOG:-}
MODNAME=${MODNAME:-splash}
# ivf's die de module claimt: <payload-bestand>=<doelbestand>
IVFS="TranLogo.ivf=TranLogo.ivf ExitLogo.ivf=ExitLogo.ivf"
HEALTHY_AT=180

upg() { read -r u _ < "$UPTIME" 2>/dev/null; _UP=${u%%.*}; }
mlog() { upg; printf '[%s] [%s] %s\n' "${_UP:-0}" "$MODNAME" "$*" >> "${G_LOG:-$AA_M/mod.log}" 2>/dev/null; }
md5g() { _mf="$TMPD/.mg.$$"; mkdir -p "$TMPD" 2>/dev/null; md5sum "$1" > "$_mf" 2>/dev/null || { MD5V=; return 1; }; read -r MD5V _ < "$_mf" 2>/dev/null || MD5V=; rm -f "$_mf" 2>/dev/null; }
# BOOT-TELLER (2026-12-04): in het harnas kan md5sum vervangen worden door een stub die
# aanroepen telt in /flags/md5.calls - de boot-fase mag md5sum NOOIT aanroepen op een ivf
# (zie besluit 2026-12-03/04). Buiten het harnas is dit de echte md5sum.
MD5SUM=${MD5SUM:-md5sum}
md5g() { _mf="$TMPD/.mg.$$"; mkdir -p "$TMPD" 2>/dev/null; $MD5SUM "$1" > "$_mf" 2>/dev/null || { MD5V=; return 1; }; read -r MD5V _ < "$_mf" 2>/dev/null || MD5V=; rm -f "$_mf" 2>/dev/null; }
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
# ivf_header_ok <bestand>: IVF-header-check zonder awk/hex-toewijzing (bb1.19):
#   bytes 1-4 = "DKIF", 9-12 = "VP80", 13-14 LE = breedte 800, 15-16 LE = hoogte 480.
# dd+od = 2 forks; vergelijkt als decimale strings (od -t u1 geeft 0-255 per byte).
# busybox 1.19 od ondersteunt -t u1 (getest). width/height als $(( )) uit od-velden.
ivf_header_ok() {
    _f=$1
    [ -f "$_f" ] || return 1
    _h=$(dd if="$_f" bs=1 count=16 2>/dev/null | od -A n -t u1 2>/dev/null)
    set -- $_h
    [ $# -ge 16 ] || return 1
    [ "$1" = 68 ] && [ "$2" = 75 ] && [ "$3" = 73 ] && [ "$4" = 70 ] || return 1   # DKIF
    [ "$9" = 86 ] && [ "${10}" = 80 ] && [ "${11}" = 56 ] && [ "${12}" = 48 ] || return 1 # VP80
    # positionele params >= 10 MOETEN als ${N}: bb1.19 ash parst $10 als ${1}0, $13 als ${1}3
    _w=$(( ${13} + ${14} * 256 )); _hgt=$(( ${15} + ${16} * 256 ))
    [ "$_w" = 800 ] && [ "$_hgt" = 480 ] || return 1
    return 0
}
# payload_ok <payload-bestand>: bestaat + IVF-header OK
payload_ok() { [ -f "$AA_M/payload/$1" ] && ivf_header_ok "$AA_M/payload/$1"; }
# size_of <bestand> -> zet SIZEV (bytes; leeg bij fout). busybox 1.19 stat -c %s = 1 fork.
size_of() { SIZEV=$(stat -c %s "$1" 2>/dev/null) || SIZEV=; }
# payload_size <payload-bestand> -> zet SIZEV (grootte payload; leeg als afwezig)
payload_size() { size_of "$AA_M/payload/$1"; }
# mount_one <payload> <doel>: bind-mount file over file. rc 0 = gemount.
mount_one() {
    _src=$1; _dst=$2
    mounted "$_dst" && return 1
    [ -f "$RES/$_dst" ] || return 1                     # stock-doel moet bestaan
    if mount --bind "$_src" "$RES/$_dst" 2>/dev/null; then return 0; fi
    return 1
}
# count_ok_payloads: zet N_OK (aantal payloads dat mountbaar is)
count_ok() {
    N_OK=0
    for pair in $IVFS; do
        _pb=${pair%%=*}; _db=${pair#*=}
        payload_ok "$_pb" && N_OK=$((N_OK + 1))
    done
}

FASE=${1:-check}
T_ARG=${2:-}
upg

case "$FASE" in
check)
    # alleen lezen: minstens een payload moet aanwezig + header-OK zijn; elk doelbestand
    # dat we zouden mounten moet bestaan en niet al gemount zijn.
    count_ok
    [ "$N_OK" -ge 1 ] || { mlog "check: geen geldige payload -> skip"; exit 1; }
    for pair in $IVFS; do
        _pb=${pair%%=*}; _db=${pair#*=}
        payload_ok "$_pb" || continue
        [ -f "$RES/$_db" ] || { mlog "check: doel $RES/$_db ontbreekt -> skip"; exit 1; }
        mounted "$RES/$_db" && { mlog "check: $RES/$_db al gemount -> skip"; exit 1; }
    done
    mlog "check OK ($N_OK payload(s) geldig)"
    exit 0
    ;;
mount)
    # mount ALLE geldige payloads (per bestand atomair). Minstens een moet lukken, anders rc1.
    count_ok
    [ "$N_OK" -ge 1 ] || { mlog "mount: geen geldige payload -> stock"; exit 1; }
    _ok=0
    for pair in $IVFS; do
        _pb=${pair%%=*}; _db=${pair#*=}
        payload_ok "$_pb" || { mlog "mount: $_pb ongeldig/afwezig -> overgeslagen"; continue; }
        [ -f "$RES/$_db" ] || { mlog "mount: doel $RES/$_db ontbreekt -> overgeslagen"; continue; }
        if mount_one "$AA_M/payload/$_pb" "$_db"; then
            mlog "mount: $_db bind OK"
            _ok=$((_ok + 1))
        else
            mlog "mount: $_db bind MISLUKT -> overgeslagen"
        fi
    done
    [ "$_ok" -ge 1 ] && exit 0
    mlog "mount: geen enkele bind gelukt -> stock"
    exit 1
    ;;
verify)
    # BOOT-VERIFY (besluit 2026-12-03/04): ALLEEN mount-check + goedkope grootte-check.
    # GEEN md5 van de ivf (1,2 MB binnen 1 s budget -> timeout -> rc2; zie 30-boot-splash8a).
    # Per bestand: bind in /proc/mounts EN stat-grootte van het gemount doel = payload-grootte.
    # md5/header blijven in check/mount (payload-kant) en guard-status.sh verify/arm.
    # Bij misser: unmount; lukt de unmount niet -> rc2 (actief, strikt geteld).
    _bad=0; _rc=0
    for pair in $IVFS; do
        _pb=${pair%%=*}; _db=${pair#*=}
        _dst=$RES/$_db
        payload_ok "$_pb" || continue
        if ! mounted "$_dst"; then mlog "verify: $_db niet in mounts"; _bad=$((_bad+1)); continue; fi
        payload_size "$_pb"; _ps=$SIZEV
        size_of "$_dst"; _ds=$SIZEV
        if [ -n "$_ps" ] && [ "$_ds" = "$_ps" ]; then mlog "verify OK: $_db (mount + grootte $_ds)"; else
            mlog "verify: $_db grootte $_ds != payload $_ps -> unmount"
            umount "$_dst" 2>/dev/null
            if mounted "$_dst"; then mlog "verify: $_db unmount FAALDE -> rc2"; _rc=2; else _bad=$((_bad+1)); fi
        fi
    done
    [ "$_rc" = 2 ] && exit 2
    [ "$_bad" -eq 0 ] && { mlog "verify OK (mount-check, alle gemounten ivf's)"; exit 0; }
    mlog "verify: $_bad bestand(en) niet gemount -> rc1"
    exit 1
    ;;
umount)
    # unmount ALLE door deze module gemounte doelen (terug = fabrieksvideo)
    rc=0
    for pair in $IVFS; do
        _pb=${pair%%=*}; _db=${pair#*=}
        _dst=$RES/$_db
        if mounted "$_dst"; then umount "$_dst" 2>/dev/null; mounted "$_dst" && { rc=2; mlog "umount: $_dst faalde"; }; fi
    done
    mlog "umount rc=$rc"
    exit $rc
    ;;
health)
    # gezond = Opera leeft na 180 s + minstens een ivf gemount (zelfde mechaniek als uib2/
    # uiterm: "Opera leeft" is het criterium, besluit 2026-11-30 vraag 5). De splash kan
    # Opera niet crashen (reset_board=no), maar een kapotte video mag ook geen hang geven -
    # dat vangt dit oordeel: mount weg of Opera dood = ongezond.
    t=$T_ARG; case "$t" in ''|*[!0-9]*) upg; t=$_UP ;; esac
    [ "$t" -ge "$HEALTHY_AT" ] || { mlog "health: t=$t < $HEALTHY_AT -> rc3"; exit 3; }
    _m=0
    for pair in $IVFS; do
        _pb=${pair%%=*}; _db=${pair#*=}
        mounted "$RES/$_db" && _m=$((_m+1))
    done
    if find_pidg opera && [ "$_m" -ge 1 ]; then
        mlog "health OK @${t}s (opera=$PIDV mounts=$_m)"
        exit 0
    fi
    mlog "health FAIL @${t}s (opera=$PIDV mounts=$_m)"
    exit 1
    ;;
fingerprint)
    # fp identificeert de payload-set, in GELDIG state-formaat: waarden mogen alleen
    # [a-z0-9._+:-] zijn (g_read_state) - hoofdletters/';' in de fp maakten hoofd en .bak
    # onleesbaar -> verse state (state-verlies, 32-state-verlies.txt). Daarom:
    # splash:<md5-8 van TranLogo>:<md5-8 van ExitLogo> (kleine letters, geen ';', <= 64 tekens).
    # 2026-12-04: GEEN md5 van de ivf (1,2 MB) - ook niet in fingerprint: de boot roept
    # fingerprint aan met het 1 s mount-budget en een ivf-md5 loopt daar tegenaan (rc2,
    # 30-boot-splash8a.txt). Net als uib2 (PROOF = klein bestand): hier is de goedkopere
    # vingerafdruk de bestandsgrootte (stat, 0 zware forks) per gemount ivf:
    # splash:<grootte-tran>:<grootte-exit> - identificeert de payload even goed (de payload-set
    # is per bestandgrootte uniek; een verkeerde bind wijkt in grootte af, zie verify).
    _fp=
    for pair in $IVFS; do
        _pb=${pair%%=*}; _db=${pair#*=}
        if mounted "$RES/$_db"; then
            size_of "$RES/$_db"
            _fp="$_fp:$SIZEV"
        fi
    done
    [ -n "$_fp" ] && { echo "splash${_fp}"; exit 0; }
    echo ""
    exit 0
    ;;
*)
    echo "mod.sh splash: onbekende fase '$FASE'" >&2
    exit 1
    ;;
esac
