#!/system/bin/sh
# KernelInk zone discovery for heterogeneous 6.6/6.12 devices.
#
# Usage: SYS=/sys sh discover-zones.sh [profile-file]
# Output:
#   kind=cpu|fallback|profile|none
#   zones=comma-separated-selected-types
#   all=comma-separated-observed-types
#
# A profile can override the generic heuristic with:
#   zones=cpu-0-0-0,cpu-1-0-0
#
# The kernel module receives the selected names through the `zones=` module
# parameter; it does not need to know each vendor's naming scheme.

SYS=${TW_SYS:-/sys}
PROFILE=$1

# Explicit profile wins; unknown profiles fall through to the generic scan.
if [ -n "$PROFILE" ] && [ -r "$PROFILE" ]; then
    _pz=""
    while IFS='=' read -r _pk _pv; do
        [ "$_pk" = "zones" ] && { _pz=$_pv; break; }
    done < "$PROFILE"
    if [ -n "$_pz" ]; then
        printf 'kind=profile\nzones=%s\n' "$_pz"
        exit 0
    fi
fi

_phys=""
_fall=""
_other=""
_all=""
_seen=""
_pn=0
_fn=0
_on=0
_an=0

for _z in "$SYS"/class/thermal/thermal_zone*; do
    [ -d "$_z" ] || continue
    _ty=""
    IFS= read -r _ty < "$_z/type" 2>/dev/null || continue
    [ -n "$_ty" ] || continue
    case ",$_seen," in
        *",$_ty,"*) continue ;;
    esac
    _seen="$_seen,$_ty"
    if [ "$_an" -lt 80 ]; then
        if [ -z "$_all" ]; then _all=$_ty; else _all="$_all,$_ty"; fi
        _an=$(( _an + 1 ))
    fi
    _lt=$(printf '%s' "$_ty" | tr 'A-Z' 'a-z')
    case "$_lt" in
        cpu_therm*|cpu-therm*|cpuss*|soc*thermal*|soc-thermal*|apc*|tscpu*|mtktsap*)
            if [ "$_fn" -lt 8 ]; then
                if [ -z "$_fall" ]; then _fall=$_ty; else _fall="$_fall,$_ty"; fi
                _fn=$(( _fn + 1 ))
            fi
            ;;
        cpu|cpu[0-9]*|cpu-*|cpu_*|mtktscpu*|big|mid|lit|little|cluster[0-9]*|cluster-*|cluster_*)
            if [ "$_pn" -lt 40 ]; then
                if [ -z "$_phys" ]; then _phys=$_ty; else _phys="$_phys,$_ty"; fi
                _pn=$(( _pn + 1 ))
            fi
            ;;
        *)
            if [ "$_on" -lt 80 ]; then
                if [ -z "$_other" ]; then _other=$_ty; else _other="$_other,$_ty"; fi
                _on=$(( _on + 1 ))
            fi
            ;;
    esac
done

if [ -n "$_phys" ]; then
    _kind=cpu
    _sel=$_phys
elif [ -n "$_fall" ]; then
    _kind=fallback
    _sel=$_fall
else
    _kind=none
    _sel=""
fi

printf 'kind=%s\nzones=%s\n' "$_kind" "$_sel"
if [ -n "$_fall" ]; then
    printf 'fallback=%s\n' "$_fall"
fi
if [ -n "$_other" ]; then
    printf 'excluded=%s\n' "$_other"
fi
if [ -n "$_all" ]; then
    printf 'all=%s\n' "$_all"
fi
