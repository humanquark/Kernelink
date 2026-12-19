#!/system/bin/sh
# KernelInk boot-time loader
MODDIR=${0%/*}
KO="$MODDIR/kernel/kernelink.ko"

if [ -r "$KO" ]; then
    insmod "$KO" wall_c=95 2>/dev/null
fi
