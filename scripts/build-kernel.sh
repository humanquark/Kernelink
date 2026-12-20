#!/system/bin/sh
# Build one KernelInk .ko against one prepared kernel tree.
# Usage: sh scripts/build-kernel.sh /path/to/kernel-tree
# Output: dist/kernel/<kernelrelease>/kernelink.ko
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KDIR=${1:?usage: build-kernel.sh /path/to/prepared/kernel-tree}
REL=$(make -s -C "$KDIR" ARCH=arm64 LLVM=1 kernelrelease 2>/dev/null | tail -n1)
[ -n "$REL" ] || { echo "cannot determine kernelrelease for $KDIR" >&2; exit 1; }
make -C "$KDIR" M="$ROOT/kernel" ARCH=arm64 LLVM=1 modules
STG="$KDIR/android/abi_gki_aarch64.stg"
if [ -f "$STG" ]; then
    if command -v python3 >/dev/null 2>&1; then
        python3 "$ROOT/scripts/check-kmi.py" "$ROOT/kernel/kernelink.ko" "$STG"
    else
        echo "python3 not found; skipped GKI KMI symbol check" >&2
    fi
fi
OUT="$ROOT/dist/kernel/$REL"
mkdir -p "$OUT"
cp "$ROOT/kernel/kernelink.ko" "$OUT/kernelink.ko"
echo "$OUT/kernelink.ko"
