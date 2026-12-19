#!/system/bin/sh
# Build KernelInk kernel module against a prepared kernel tree.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KDIR=${KDIR:-/root/workspace/android_kernel_oneplus_sm8750-oneplus-sm8750_b_16.0.0_ace_6}
make -C "$KDIR" M="$ROOT/kernel" ARCH=arm64 LLVM=1 modules
