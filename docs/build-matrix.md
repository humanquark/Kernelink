# KernelInk build matrix

KernelInk is one source tree but **not one binary for every phone**. Linux
modules carry an exact `vermagic` and may depend on kernel-specific symbol
CRCs. Build once per target kernel tree/config and publish each `.ko` separately.

## Layout used by service.sh

`service.sh` first looks for:

```text
kernel/<uname -r>/kernelink.ko
```

and falls back to:

```text
kernel/kernelink.ko
```

A multi-kernel package can therefore contain several directories:

```text
kernel/
  6.6.118-android15-8-g9bc34d5b0c79-abogki537459655-4k/kernelink.ko
  6.12.xx-android16-.../kernelink.ko
```

## Build command

```sh
sh scripts/build-kernel.sh /path/to/prepared/kernel
```

The script writes `dist/kernel/<kernelrelease>/kernelink.ko`.

For a vendor kernel with a backported thermal API, override the trip ABI:

```sh
KCFLAGS=-DKERNELINK_USE_LEGACY_TRIP_API=1 \
  sh scripts/build-kernel.sh /path/to/vendor-kernel
```

Use `0` to force the 6.10+ locked iterator API.

## Tested / target rows

| Branch | Kernel tree | Status |
|---|---|---|
| android15-6.6 OnePlus SM8750 | current OnePlus Ace 6 tree | build + API compile |
| linux-6.12 upstream | `/root/workspace/linux-6.12` | object compile; full vmlinux/Module.symvers test pending |
| android16-6.12 GKI | target source needed | pending |
| MediaTek 6.6 | target source needed | pending, generic zone scanner ready |
| MediaTek 6.12 | target source needed | pending, generic zone scanner ready |
| Exynos / Tensor 6.6/6.12 | target source needed | pending, generic zone scanner ready |

Before publishing a row, check:

- `make ... modules` passes with the target `Module.symvers`;
- `vermagic` matches the target kernel;
- required thermal/cpufreq/freq_qos symbols resolve;
- `insmod` / `rmmod` and at least one control cycle work on the target device.
