#!/system/bin/sh
# KernelInk late-boot loader with a minimal boot-loop guard.
#
# The module is loaded from service.sh (late_start), not post-fs-data, so a
# failed init does not run before Android has a chance to boot.  A pending
# marker is kept only while insmod is executing.  If the kernel panics during
# module init, the next boot sees "pending" and refuses to auto-load again.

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
LOG="$MODDIR/load.log"
VER=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null | head -n1)
[ -n "$VER" ] || VER=unknown

log_now() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$*" >> "$LOG" 2>/dev/null
}

mkdir -p "$MODDIR" 2>/dev/null
# Keep the loader log small; service scripts can be called again after updates.
if [ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 32768 ]; then
    : > "$LOG" 2>/dev/null
fi

_state=""
[ -f "$STATE" ] && IFS= read -r _state < "$STATE" 2>/dev/null
case "$_state" in
    "$VER":pending)
        printf '%s:blocked\n' "$VER" > "$STATE" 2>/dev/null
        log_now "previous load attempt was not confirmed; blocked auto-load (delete $STATE and reboot to retry)"
        exit 0
        ;;
    "$VER":blocked)
        log_now "auto-load is blocked (delete $STATE and reboot to retry)"
        exit 0
        ;;
esac

if [ ! -r "$KO" ]; then
    printf '%s:failed\n' "$VER" > "$STATE" 2>/dev/null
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
    log_now "insmod failed rc=$_rc; will retry next boot"
    exit 0
fi
printf '%s:ok\n' "$VER" > "$STATE" 2>/dev/null
log_now "kernelink loaded"
exit 0
