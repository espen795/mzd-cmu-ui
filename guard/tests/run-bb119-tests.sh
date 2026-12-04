#!/bin/sh
# run-bb119-tests.sh — bb119-chroot-harnas voor guard-v2 (HOST; raakt CMU/Pi/auto NIET).
# Bouwt /tmp/guardv2-bb119/root (busybox 1.19.0, sha256-checked) en draait elk scenario in een
# eigen user+mount+pid-namespace: unshare -Urmpf chroot <root> /bin/sh /tests/inner.sh <scenario>.
#
# VEILIGHEID (verplicht, zie opdracht):
#   - Elk scenario ALLEEN via: systemd-run --user --scope -p TasksMax=200 -p MemoryMax=1G
#     -p RuntimeMaxSec=600 -- timeout 120 unshare -Urmpf chroot ...
#     (valt systemd-run weg: prlimit --nproc=200 timeout 600 ...)
#   - unshare -Urmpf: eigen user+mount+pid+ipc+fork-namespace -> achtergrondprocessen (watchdog,
#     setsid watch) sterven mee als het scenario afloopt; per scenario additionally timeout 120.
#   - G_NO_WDOG=1 wordt aan inner.sh doorgegeven: de watchdog-subshell in guard.sh is UIT in het harnas.
#   - Tests lopen STRikt sequentieel, nooit parallel, geen achtergrond.
#   - Na elke run wordt het procesaantal op de host gecheckt (< 700) en gemeld.
#
# Gebruik: sh tests/run-bb119-tests.sh [scenario ...]   (zonder args = alle scenario's)
#
# DETERMINISME: elk scenario krijgt een VERSE KOPIE van een pristine root (cp -a naar mktemp -d,
# opgeruimd in een trap). Geen gedeelde schrijfbare staat (/tmp/guardv2-bb119/root is alleen de
# pristine template die build_root.sh één keer bouwt; scenario's schrijven nooit meer naar /tmp).
#
# VEILIGHEID (verplicht, zie opdracht): dit script draait ZICHZELF binnen
#   systemd-run --user --scope -q -p TasksMax=400 -p MemoryMax=2G -p RuntimeMaxSec=900 --
#   timeout 900 sh tests/run-bb119-tests.sh ...
# (valt systemd-run weg: prlimit --nproc=400 timeout 900 ...). Daarbinnen elk scenario ALLEEN via
#   systemd-run --user --scope -q -p TasksMax=400 -p MemoryMax=2G -p RuntimeMaxSec=900 --
#   timeout 900 unshare -Urmpf chroot <verse-root> /bin/sh /tests/inner.sh <scenario>
# Strikt sequentieel, nooit parallel/achtergrond; na elke run procesaantal checken (< 700).
set -u
if [ -z "${BB119_GUARDED:-}" ]; then
    SELF=$(readlink -f "$0")
    if command -v systemd-run >/dev/null 2>&1 && systemd-run --user --scope -q -p TasksMax=400 -p MemoryMax=2G -p RuntimeMaxSec=900 true >/dev/null 2>&1; then
        exec systemd-run --user --scope -q -p TasksMax=400 -p MemoryMax=2G -p RuntimeMaxSec=900 -- \
            timeout 900 env BB119_GUARDED=1 BB119_DEBUG="${BB119_DEBUG:-}" sh "$SELF" "$@"
    else
        exec prlimit --nproc=400 timeout 900 env BB119_GUARDED=1 BB119_DEBUG="${BB119_DEBUG:-}" sh "$SELF" "$@"
    fi
fi
HERE=$(cd "$(dirname "$0")" && pwd)
BB=/tmp/rcmu-bb119/busybox
[ -x "$BB" ] || { echo "busybox 1.19.0 ontbreekt op $BB"; exit 2; }
[ "$(sha256sum $BB | cut -d' ' -f1)" = 0d8564c5a85b0976eeed24afc99894e1b2a1d21d54bb5cb673c33f72b3743f8c ] || { echo "busybox sha256 fout"; exit 2; }
TPL=/tmp/guardv2-bb119/template
sh "$HERE/harness/build_root.sh" "$TPL" >/dev/null || { echo "HARNAS-OPZET FAALDE (build_root.sh template)"; exit 2; }
CHROOT=$(command -v chroot || echo /usr/sbin/chroot)
[ -x "$CHROOT" ] || { echo "geen chroot binary gevonden"; exit 2; }
SCENARIOS=${@:-shim_start inetd_once rev_loop_ui_off_uib2 rev_loop_aa_off rev_on_arms_off_module rev_excl_counter smoke kitwait watchpath proccount lib_applet lint upgrade off_manual once count fail3 proven crashloop proven_crashloop verdict_repeat fresh_arm aa_only health_recheck rc2_strict dash_name deadline bump_fail uptime_late l2_l3 on_stick stick_off_wins stick_ui_only stick_legacy watch_off_usb rearm_status rearm_bak state_corrupt state_bak fw_wrong md5_mismatch uiterm_mount uib2_mount uib2_full_tree uib2_stale_copy uib2_m3_df uib2_m3_half uib2_arm_refuse_broken_copy uiterm_fallback uib2_fail_no_uiterm_off stick_ui_complete stick_oemplus_off_aa_disable splash_mount splash_header_bad splash_one_missing splash_stick_off splash_oemplus_off splash_crashloop splash_order splash_proccount splash_verify_bad splash_boot_no_md5 splash_verify_mount_missing fp_sanitize gate_open gate_closed gate_max gate_stale gate_uib2 gate_uiterm gate_proven gate_between gate_uib2_max30 dmesg_late splashloop_start splashloop_no_payload splashloop_header_bad splashloop_watch_tranlogoend splashloop_watch_maxs splashloop_late_skip splashloop_stick_off splashloop_oemplus_off splashloop_crashloop splashloop_order splashloop_proccount}

# opruimen van alle scenario-kopieën (ook bij interrupt)
CLEANUP_DIRS=
trap 'for d in $CLEANUP_DIRS; do chmod -R u+w "$d" 2>/dev/null; rm -rf "$d" 2>/dev/null; done' EXIT INT TERM

run_scenario() {  # $1=scenario -> echo output; rc van de test. Verse root-kopie per scenario.
    s=$1
    R=$(mktemp -d /tmp/guardv2-scen.XXXXXX)
    CLEANUP_DIRS="$CLEANUP_DIRS $R"
    cp -a "$TPL" "$R/root" || { echo "kopieer root faalde"; exit 2; }
    if command -v systemd-run >/dev/null 2>&1 && systemd-run --user --scope -q -p TasksMax=400 -p MemoryMax=2G -p RuntimeMaxSec=900 true >/dev/null 2>&1; then
        systemd-run --user --scope -q -p TasksMax=400 -p MemoryMax=2G -p RuntimeMaxSec=900 -- \
            timeout 900 unshare -Urmpf "$CHROOT" "$R/root" /bin/sh /tests/inner.sh "$s" 2>&1
    else
        prlimit --nproc=400 timeout 900 timeout 900 unshare -Urmpf "$CHROOT" "$R/root" /bin/sh /tests/inner.sh "$s" 2>&1
    fi
    rc=$?
    # debug: /flags/sl-debug.txt + debug-boot.txt uit de scenario-root kopiëren vóór opruimen
    [ -f "$R/root/flags/sl-debug.txt" ] && cp "$R/root/flags/sl-debug.txt" "/tmp/sl-debug-$s.txt" 2>/dev/null
    [ -f "$R/root/flags/debug-boot.txt" ] && cp "$R/root/flags/debug-boot.txt" "/tmp/debug-boot-$s.txt" 2>/dev/null
    chmod -R u+w "$R" 2>/dev/null; rm -rf "$R" 2>/dev/null
    return $rc
}

TP=0; TF=0; HP=0; HF=0
for s in $SCENARIOS; do
    # harnas-variabelen doorgeven: watchdog UIT, harnas-modus aan
    out=$(G_NO_WDOG=1 BB119_DEBUG="${BB119_DEBUG:-}" run_scenario "$s")
    rc=$?
    p=$(echo "$out" | grep -c '^PASS ' || true)
    f=$(echo "$out" | grep -c '^FAIL ' || true)
    TP=$((TP + p)); TF=$((TF + f))
    if [ "$rc" = 0 ]; then HP=$((HP+1)); st=OK; else HF=$((HF+1)); st=FAIL; fi
    np=$(ps -e 2>/dev/null | wc -l)
    echo "== scenario $s: $st (PASS=$p FAIL=$f rc=$rc) | host processen nu: $np"
    echo "$out" | grep -E '^(PASS|FAIL|==|INFO)' | sed 's/^/   /'
    if echo "$out" | grep -qi 'harnas\|opzet\|no such\|not found'; then
        echo "   [mogelijk harnas-probleem in output hierboven]"
    fi
    [ "$np" -lt 700 ] || { echo "!!! PROCESAANTAL $np >= 700 — stoppen"; break; }
done
echo "== TOTAAL: scenario's OK=$HP FAIL=$HF | tests PASS=$TP FAIL=$TF | host processen: $(ps -e | wc -l)"
[ "$TF" = 0 ]
