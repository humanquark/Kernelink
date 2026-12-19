#!/system/bin/sh
# KernelInk loading is intentionally deferred to service.sh (late_start).
# Loading a kernel module at post-fs-data makes an init panic a boot loop.
exit 0
