#!/bin/sh
# splash-payload.sh <dir-with-ivfs> - put ivf files from a dir into the splash module payload,
# checkt de IVF-header (DKIF/VP80/800x480) en werkt MANIFEST.md5 bij.
# Usage (on the HOST, from the repo root):
#   sh guard/tools/splash-payload.sh splash/out/       # the rendered videos
#   sh guard/tools/splash-payload.sh <dir>             # e.g. factory files as placeholder
# Recognizes: TranLogo.ivf and ExitLogo.ivf (case-insensitive name; the canonical payload
# name is exactly TranLogo.ivf / ExitLogo.ivf). Other .ivf files are rejected
# (the module only mounts these two: TranLogo=boot ~23 s, ExitLogo=shutdown;
# LoopLogo/newLoopLogo start at ~5.2 s from init and are OUT of scope).
# After running: commit the payload + MANIFEST.md5 (own paths only!).
# Header check (same rules as mod.sh ivf_header_ok): bytes 1-4 "DKIF", 9-12 "VP80",
# bytes 13-14 LE width = 800, 15-16 LE height = 480.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
MOD=$HERE/../cmu/modules/splash
SRC=${1:-}
[ -n "$SRC" ] && [ -d "$SRC" ] || { echo "usage: sh $0 <dir-with-ivfs>"; exit 1; }
[ -d "$MOD/payload" ] || { echo "payload dir missing: $MOD/payload"; exit 1; }

ivf_ok() {
    f=$1
    [ -f "$f" ] || return 1
    h=$(dd if="$f" bs=1 count=16 2>/dev/null | od -A n -t u1 2>/dev/null)
    set -- $h
    [ $# -ge 16 ] || return 1
    [ "$1" = 68 ] && [ "$2" = 75 ] && [ "$3" = 73 ] && [ "$4" = 70 ] || return 1   # DKIF
    # positionele params >= 10 MOETEN als ${N}: bb1.19 ash parst $10 als ${1}0 (getest)
    [ "$9" = 86 ] && [ "${10}" = 80 ] && [ "${11}" = 56 ] && [ "${12}" = 48 ] || return 1 # VP80
    w=$(( ${13} + ${14} * 256 )); hh=$(( ${15} + ${16} * 256 ))
    [ "$w" = 800 ] && [ "$hh" = 480 ] || return 1
    return 0
}

rc=0; n=0
for name in TranLogo ExitLogo; do
    f=
    for e in "$SRC"/*.ivf "$SRC"/*.IVF; do
        [ -e "$e" ] || continue
        b=$(basename "$e"); b=${b%.*}
        lb=$(printf '%s' "$b" | tr 'A-Z' 'a-z')
        case "$name" in
            TranLogo) [ "$lb" = tranlogo ] && f=$e ;;
            ExitLogo) [ "$lb" = exitlogo ] && f=$e ;;
        esac
    done
    if [ -z "$f" ]; then
        echo "NOTE: no ${name}.ivf in $SRC (payload file NOT set; the module then mounts only the other)"
        continue
    fi
    if ! ivf_ok "$f"; then
        echo "REJECT: $f is not a valid IVF/VP8 800x480 (header check failed) - NOT copied"
        rc=1
        continue
    fi
    cp "$f" "$MOD/payload/${name}.ivf" || { echo "kopieren faalde: $f"; rc=1; continue; }
    echo "OK: $f -> payload/${name}.ivf ($(md5sum "$MOD/payload/${name}.ivf" | cut -d' ' -f1))"
    n=$((n + 1))
done
if [ "$n" -ge 1 ] && [ "$rc" = 0 ]; then
    ( cd "$MOD" && md5sum mod.sh module.conf payload/TranLogo.ivf payload/ExitLogo.ivf > MANIFEST.md5 ) \
        && echo "MANIFEST.md5 bijgewerkt ($n ivf(s))" || { echo "MANIFEST-schrijven faalde"; exit 1; }
    echo "Done. Commit only the splash paths: git add -- guard/cmu/modules/splash"
    exit 0
fi
exit $rc
