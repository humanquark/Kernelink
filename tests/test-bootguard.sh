#!/bin/sh
# Service bootloop/forced-reboot/safe-mode regression tests.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=${TMPDIR:-/tmp}/ki-bootguard-test.$$
rm -rf "$TMP"
mkdir -p "$TMP/mod/kernel" "$TMP/mod/scripts" "$TMP/mod/profiles" "$TMP/bin" "$TMP/sys/class/thermal/thermal_zone0" "$TMP/sys/devices/system/cpu/cpufreq/policy0"
trap 'rm -rf "$TMP"' EXIT

cp "$ROOT/service.sh" "$TMP/mod/service.sh"
cp "$ROOT/module.prop" "$TMP/mod/module.prop"
cp "$ROOT/scripts/discover-zones.sh" "$TMP/mod/scripts/"
cp "$ROOT/profiles/default.conf" "$TMP/mod/profiles/"
cp "$ROOT/README.md" "$TMP/mod/" 2>/dev/null || true
printf 'cpu-0-0-0\n' > "$TMP/sys/class/thermal/thermal_zone0/type"
printf 'x\n' > "$TMP/mod/kernel/kernelink.ko"
# Use the stub getprop/insmod before real tools.
sed -i 's#^PATH=.*#PATH='"$TMP"'/bin:$PATH#' "$TMP/mod/service.sh"
cat > "$TMP/bin/getprop" <<'EOS'
#!/bin/sh
if [ -f "$BOOT_REASON_FILE" ] && [ "$1" = "ro.boot.bootreason" ]; then
    cat "$BOOT_REASON_FILE"
fi
exit 0
EOS
cat > "$TMP/bin/insmod" <<'EOS'
#!/bin/sh
printf '%s\n' "$*" >> "$INSMOD_LOG"
exit "${INSMOD_RC:-0}"
EOS
chmod +x "$TMP/bin/getprop" "$TMP/bin/insmod"
INSMOD_LOG="$TMP/insmod.log"
BOOT_REASON_FILE="$TMP/bootreason"
INSMOD_RC=0

run_boot() {
    : > "$INSMOD_LOG"
    TW_SYS="$TMP/sys" INSMOD_LOG="$INSMOD_LOG" BOOT_REASON_FILE="$BOOT_REASON_FILE" INSMOD_RC="$INSMOD_RC" \
        sh "$TMP/mod/service.sh" >/dev/null 2>&1 || true
}
fail() { echo "FAIL: $*" >&2; exit 1; }
assert_file() { [ -e "$1" ] || fail "missing $1"; }
assert_no_file() { [ ! -e "$1" ] || fail "unexpected $1"; }
assert_insmod() { [ -s "$INSMOD_LOG" ] || fail "insmod was not called"; }
assert_no_insmod() { [ ! -s "$INSMOD_LOG" ] || fail "insmod should not be called"; }

# 1. normal load
printf '95\n' > "$TMP/mod/wall.conf" 2>/dev/null || true
run_boot
assert_insmod
grep -q 'wall_c=95' "$INSMOD_LOG" || fail "wall_c missing"
assert_file "$TMP/mod/.load_state"
assert_no_file "$TMP/mod/bootloop_detected"
! grep -q 'Bootloop detected' "$TMP/mod/module.prop" || fail "card marker after normal boot"
[ "$(wc -l < "$TMP/mod/boot_history")" -ge 1 ] || fail "history not appended"

# 2. incomplete init -> safe mode
VER=$(sed -n 's/^version=//p' "$TMP/mod/module.prop" | head -n1)
printf '%s:pending\n' "$VER" > "$TMP/mod/.load_state"
rm -f "$TMP/mod/boot_history" "$TMP/mod/bootloop_detected" "$TMP/mod/safe_next"
run_boot
assert_no_insmod
assert_file "$TMP/mod/bootloop_detected"
assert_file "$TMP/mod/safe_next"
grep -q '［Bootloop detected］' "$TMP/mod/module.prop" || fail "card marker missing"

# 3. safe mode skip
run_boot
assert_no_insmod
assert_file "$TMP/mod/bootloop_detected"

# 4. user disables safe mode -> guarded retry; success clears markers
rm -f "$TMP/mod/safe_next" "$TMP/mod/.load_state" "$TMP/mod/boot_history"
run_boot
assert_insmod
assert_no_file "$TMP/mod/bootloop_detected"
assert_no_file "$TMP/mod/safe_next"
! grep -q 'Bootloop detected' "$TMP/mod/module.prop" || fail "card marker not cleared after recovery"

# 5. three rapid successful boots -> detection
rm -f "$TMP/mod/bootloop_detected" "$TMP/mod/safe_next" "$TMP/mod/.load_state" "$TMP/mod/boot_history"
NOW=$(date +%s)
printf '%s boot-a\n%s boot-b\n%s boot-c\n' "$NOW" "$NOW" "$NOW" > "$TMP/mod/boot_history"
: > "$BOOT_REASON_FILE"
run_boot
assert_no_insmod
assert_file "$TMP/mod/bootloop_detected"

# 6. panic boot reason with a recent load -> detection
rm -f "$TMP/mod/bootloop_detected" "$TMP/mod/safe_next" "$TMP/mod/.load_state" "$TMP/mod/boot_history"
NOW=$(date +%s)
printf '%s boot-a\n' "$NOW" > "$TMP/mod/boot_history"
printf 'kernel_panic\n' > "$BOOT_REASON_FILE"
run_boot
assert_no_insmod
assert_file "$TMP/mod/bootloop_detected"

# 7. safe mode active skip does not clear marker
rm -f "$BOOT_REASON_FILE"
run_boot
assert_no_insmod
assert_file "$TMP/mod/bootloop_detected"

# 8. failed insmod records load_error but does not trigger bootloop safe mode
rm -f "$TMP/mod/bootloop_detected" "$TMP/mod/safe_next" "$TMP/mod/.load_state" "$TMP/mod/boot_history" "$TMP/mod/load_error.txt"
INSMOD_RC=1
run_boot
INSMOD_RC=0
assert_file "$TMP/mod/load_error.txt"
grep -q 'insmod failed rc=1' "$TMP/mod/load_error.txt" || fail "load_error content missing"
assert_no_file "$TMP/mod/bootloop_detected"

echo "bootguard tests: ok"
