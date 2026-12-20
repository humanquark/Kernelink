#!/system/bin/sh
# KernelInk boot loader, boot-loop/forced-reboot guard and safe mode.
#
# Normal boot:
#   - detect previous incomplete init (.load_state pending) or rapid boots
#   - detect kernel panic/watchdog/forced-reboot boot reason with a recent load
#   - otherwise load the kernel module normally
#
# Detection:
#   - mark bootloop_detected and safe_next
#   - append the requested marker to the KernelSU module card name
#   - skip all module functions until safe mode is explicitly disabled
#
# Safe mode can be toggled by the WebUI:
#   safe_next present  -> skip loading on next boot (safe mode)
#   safe_next absent   -> one guarded recovery attempt; safe_next is re-armed
#                        while insmod runs so a crash returns to safe mode.

PATH=/system/bin:/system/xbin:/vendor/bin:/odm/bin:$PATH
export PATH

case "$0" in
  /*) MODDIR=${0%/*} ;;
  */*) MODDIR=$(cd "${0%/*}" 2>/dev/null && pwd) || MODDIR=$(pwd) ;;
  *) MODDIR=$(pwd) ;;
esac

SYS=${TW_SYS:-/sys}
KO="$MODDIR/kernel/kernelink.ko"
_REL=$(uname -r 2>/dev/null)
if [ -n "$_REL" ] && [ -r "$MODDIR/kernel/$_REL/kernelink.ko" ]; then
    KO="$MODDIR/kernel/$_REL/kernelink.ko"
fi

STATE="$MODDIR/.load_state"
HISTORY="$MODDIR/boot_history"
DETECTED="$MODDIR/bootloop_detected"
SAFE_NEXT="$MODDIR/safe_next"
LOG="$MODDIR/load.log"
MODPROP="$MODDIR/module.prop"
MARK='［Bootloop detected］'
BOOT_WINDOW=600
BOOT_LIMIT=3
VER=$(sed -n 's/^version=//p' "$MODPROP" 2>/dev/null | head -n1)
[ -n "$VER" ] || VER=unknown

log_now() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$*" >> "$LOG" 2>/dev/null
}

set_card_marker() {
    [ -f "$MODPROP" ] || return 0
    grep -qF "$MARK" "$MODPROP" 2>/dev/null && return 0
    sed "s/^name=.*/& $MARK/" "$MODPROP" > "$MODPROP.tmp" 2>/dev/null || return 0
    mv -f "$MODPROP.tmp" "$MODPROP" 2>/dev/null
}

clear_card_marker() {
    [ -f "$MODPROP" ] || return 0
    grep -qF "$MARK" "$MODPROP" 2>/dev/null || return 0
    sed "s/ $MARK//" "$MODPROP" > "$MODPROP.tmp" 2>/dev/null || return 0
    mv -f "$MODPROP.tmp" "$MODPROP" 2>/dev/null
}

mark_detected() {
    _why=$1
    printf '1\n' > "$DETECTED" 2>/dev/null
    printf '1\n' > "$SAFE_NEXT" 2>/dev/null
    set_card_marker
    rmmod kernelink 2>/dev/null
    log_now "BOOTLOOP/forced reboot detected: $_why; all module functions disabled; safe mode enabled"
}

_now=$(date +%s 2>/dev/null)
case "$_now" in ''|*[!0-9]*) _now=0 ;; esac
_bootid=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
[ -n "$_bootid" ] || _bootid="boot-$_now"

_bootreason=""
if command -v getprop >/dev/null 2>&1; then
    _bootreason=$(getprop ro.boot.bootreason 2>/dev/null)
    [ -n "$_bootreason" ] || _bootreason=$(getprop ro.boot.boot_reason 2>/dev/null)
fi
_bootreason=$(printf '%s' "$_bootreason" | tr 'A-Z' 'a-z')

prune_history() {
    [ -f "$HISTORY" ] || return 0
    _cut=$(( _now - BOOT_WINDOW ))
    : > "$HISTORY.tmp" 2>/dev/null
    while IFS=' ' read -r _ts _bid; do
        [ -n "$_ts" ] || continue
        case "$_ts" in ''|*[!0-9]*) continue ;; esac
        if [ "$_now" = 0 ] || [ "$_ts" -ge "$_cut" ]; then
            printf '%s %s\n' "$_ts" "$_bid" >> "$HISTORY.tmp" 2>/dev/null
        fi
    done < "$HISTORY"
    mv -f "$HISTORY.tmp" "$HISTORY" 2>/dev/null
}

history_count() {
    if [ -f "$HISTORY" ]; then
        wc -l < "$HISTORY" 2>/dev/null
    else
        echo 0
    fi
}

append_history() {
    if grep -q " $_bootid$" "$HISTORY" 2>/dev/null; then
        return 0
    fi
    printf '%s %s\n' "$_now" "$_bootid" >> "$HISTORY" 2>/dev/null
}

mkdir -p "$MODDIR" 2>/dev/null
# Keep the loader log small; service scripts can be called again after updates.
if [ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 32768 ]; then
    : > "$LOG" 2>/dev/null
fi

_detected=0
[ -e "$DETECTED" ] && _detected=1
_safe=0
[ -e "$SAFE_NEXT" ] && _safe=1

_ls=""
[ -f "$STATE" ] && IFS= read -r _ls < "$STATE" 2>/dev/null
_pending=0
case "$_ls" in
    "$VER":pending|"$VER":blocked) _pending=1 ;;
esac

_retry=0
if [ "$_detected" = 0 ]; then
    if [ "$_pending" = 1 ]; then
        mark_detected "previous module init did not complete"
        exit 0
    fi

    prune_history
    _count=$(history_count)
    _count=${_count:-0}
    case "$_count" in ''|*[!0-9]*) _count=0 ;; esac

    if [ -n "$_bootreason" ] && [ "$_count" -gt 0 ]; then
        case "$_bootreason" in
            *panic*|*watchdog*|*oops*|*hard_reset*|*hardreset*|*force*)
                mark_detected "boot reason=$_bootreason"
                exit 0
                ;;
        esac
    fi

    if [ "$_count" -ge "$BOOT_LIMIT" ]; then
        mark_detected "rapid boot count=$_count"
        exit 0
    fi

    if [ "$_safe" = 1 ]; then
        mark_detected "safe_next requested"
        exit 0
    fi
else
    if [ "$_safe" = 1 ]; then
        set_card_marker
        rmmod kernelink 2>/dev/null
        log_now "safe mode active; skipping all module functions"
        exit 0
    fi

    # The user explicitly disabled safe mode. Give one guarded recovery
    # attempt, but re-arm safe mode before insmod so a crash returns to safe.
    _retry=1
    rm -f "$STATE" 2>/dev/null
    printf '1\n' > "$SAFE_NEXT" 2>/dev/null
    log_now "safe mode disabled; one guarded recovery attempt"
fi

if [ ! -r "$KO" ]; then
    printf '%s:failed\n' "$VER" > "$STATE" 2>/dev/null
    printf 'kernel module not found: %s\n' "$KO" > "$MODDIR/load_error.txt" 2>/dev/null
    log_now "kernel module not found: $KO"
    exit 0
fi

_WALL=95
if [ -r "$MODDIR/wall.conf" ]; then
    _w=""
    IFS= read -r _w < "$MODDIR/wall.conf" 2>/dev/null
    case "$_w" in
        ''|*[!0-9]*) ;;
        *) [ "$_w" -ge 70 ] && [ "$_w" -le 105 ] && _WALL=$_w ;;
    esac
fi

# service.sh runs at late_start; wait briefly for thermal zones and cpufreq
# policies to exist.  Avoid a long foreground wait so boot is not delayed.
_have_zone=0
_have_policy=0
_i=0
while [ "$_i" -lt 15 ]; do
    for _z in "$SYS"/class/thermal/thermal_zone*; do
        [ -d "$_z" ] && { _have_zone=1; break; }
    done
    for _p in "$SYS"/devices/system/cpu/cpufreq/policy*; do
        [ -d "$_p" ] && { _have_policy=1; break; }
    done
    [ "$_have_zone" = 1 ] && [ "$_have_policy" = 1 ] && break
    sleep 1
    _i=$(( _i + 1 ))
done
if [ "$_have_zone" != 1 ] || [ "$_have_policy" != 1 ]; then
    printf '%s:failed\n' "$VER" > "$STATE" 2>/dev/null
    log_now "thermal/cpufreq sysfs not ready (zone=$_have_zone policy=$_have_policy); will retry next boot"
    exit 0
fi

# Discover a portable zone list before loading.  The kernel then only needs
# thermal_zone_get_zone_by_name() and does not need vendor-specific patterns.
SCANNER="$MODDIR/scripts/discover-zones.sh"
PROFILES="$MODDIR/profiles"
_zone_profile=""
_zone_kind="none"
_zones=""
if [ -r "$MODDIR/zone_profile" ]; then
    _zone_profile="$MODDIR/zone_profile"
fi
if [ -z "$_zone_profile" ] && [ -d "$PROFILES" ]; then
    _found=0
    for _raw in "$(getprop ro.soc.model 2>/dev/null)" "$(getprop ro.board.platform 2>/dev/null)" "$(getprop ro.boot.hardware 2>/dev/null)"; do
        [ -n "$_raw" ] || continue
        _key=$(printf '%s' "$_raw" | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9._-]/-/g')
        if [ -r "$PROFILES/$_key.conf" ]; then
            _zone_profile="$PROFILES/$_key.conf"
            _found=1
            break
        fi
    done
    [ "$_found" = 0 ] && [ -r "$PROFILES/default.conf" ] && _zone_profile="$PROFILES/default.conf"
fi
if [ -r "$SCANNER" ]; then
    _scan=$(sh "$SCANNER" "$_zone_profile" 2>/dev/null)
    _zone_kind=$(printf '%s\n' "$_scan" | sed -n 's/^kind=//p' | head -n1)
    _zones=$(printf '%s\n' "$_scan" | sed -n 's/^zones=//p' | head -n1)
    [ -n "$_zone_kind" ] || _zone_kind=none
    {
        printf '%s\n' "$_scan"
        printf 'profile=%s\n' "${_zone_profile##*/}"
    } > "$MODDIR/zones.discovered" 2>/dev/null
    log_now "zones: kind=$_zone_kind profile=${_zone_profile##*/} selected=${_zones:-none}"
fi

# Only the insmod window is marked pending.  insmod returns after module init;
# a kernel panic during init leaves this marker for the next boot.
if ! printf '%s:pending\n' "$VER" > "$STATE" 2>/dev/null; then
    log_now "cannot persist boot guard; refusing auto-load"
    exit 0
fi

if [ -n "$_zones" ]; then
    insmod "$KO" wall_c="$_WALL" zones="$_zones" >> "$LOG" 2>&1
else
    insmod "$KO" wall_c="$_WALL" >> "$LOG" 2>&1
fi
_rc=$?
if [ "$_rc" -ne 0 ]; then
    printf '%s:failed\n' "$VER" > "$STATE" 2>/dev/null
    {
        printf 'insmod failed rc=%s\n' "$_rc"
        dmesg 2>/dev/null | grep -i kernelink | tail -n 10
    } > "$MODDIR/load_error.txt" 2>/dev/null
    log_now "insmod failed rc=$_rc; will retry next boot"
    exit 0
fi

printf '%s:ok\n' "$VER" > "$STATE" 2>/dev/null
rm -f "$MODDIR/load_error.txt" 2>/dev/null
clear_card_marker
if [ "$_retry" = 1 ]; then
    rm -f "$DETECTED" "$SAFE_NEXT" 2>/dev/null
    : > "$HISTORY" 2>/dev/null
    append_history
    log_now "kernelink recovered; bootloop marker cleared"
else
    append_history
    log_now "kernelink loaded"
fi
exit 0
