#!/system/bin/sh
# KernelInk uninstall: module exit removes all freq_qos requests.
PATH=/system/bin:/system/xbin:/vendor/bin:/odm/bin:$PATH
export PATH

case "$0" in
  /*) MODDIR=${0%/*} ;;
  */*) MODDIR=$(cd "${0%/*}" 2>/dev/null && pwd) || MODDIR=$(pwd) ;;
  *) MODDIR=$(pwd) ;;
esac

rmmod kernelink 2>/dev/null
rm -f "$MODDIR/.load_state" "$MODDIR/load.log" "$MODDIR/wall.conf" "$MODDIR/boot_history" "$MODDIR/bootloop_detected" "$MODDIR/safe_next" 2>/dev/null
exit 0
