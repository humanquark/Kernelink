#!/system/bin/sh
# Lightweight regression tests for scripts/discover-zones.sh.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=${TMPDIR:-/tmp}/ki-zone-test.$$
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT
mk() {
    _dir="$1"; _name="$2"; _type="$3"
    mkdir -p "$_dir/class/thermal/$_name"
    printf '%s\n' "$_type" > "$_dir/class/thermal/$_name/type"
}
check() {
    _out=$(TW_SYS="$1" sh "$ROOT/scripts/discover-zones.sh" ${2:+"$2"} 2>/dev/null)
    _kind=$(printf '%s\n' "$_out" | sed -n 's/^kind=//p' | head -n1)
    _zones=$(printf '%s\n' "$_out" | sed -n 's/^zones=//p' | head -n1)
    if [ "$_kind" != "$3" ] || [ "$_zones" != "$4" ]; then
        echo "FAIL $5: kind=$_kind zones=$_zones" >&2
        exit 1
    fi
    echo "ok $5"
}

Q=$TMP/qcom
mk "$Q" thermal_zone0 cpu-0-0-0
mk "$Q" thermal_zone1 cpu-1-0-0
mk "$Q" thermal_zone2 gpu
check "$Q" "" cpu "cpu-0-0-0,cpu-1-0-0" qcom

M=$TMP/mtk
mk "$M" thermal_zone0 mtktscpu
mk "$M" thermal_zone1 mtktsap
mk "$M" thermal_zone2 battery
check "$M" "" cpu "mtktscpu" mtk

F=$TMP/fallback
mk "$F" thermal_zone0 cpuss-0
mk "$F" thermal_zone1 gpu
check "$F" "" fallback "cpuss-0" fallback

E=$TMP/exynos
mk "$E" thermal_zone0 cpu0
mk "$E" thermal_zone1 BIG
mk "$E" thermal_zone2 MID
mk "$E" thermal_zone3 LIT
mk "$E" thermal_zone4 gpu
mk "$E" thermal_zone5 soc_thermal
check "$E" "" cpu "cpu0,BIG,MID,LIT" exynos

P=$TMP/profile
mkdir -p "$P"
printf 'zones=cpu-0-0-0,cpu-1-0-0\n' > "$P/p.conf"
check "$Q" "$P/p.conf" profile "cpu-0-0-0,cpu-1-0-0" profile
