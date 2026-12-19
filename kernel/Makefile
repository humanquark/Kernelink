# KernelInk kernel module
# Build against the prepared OnePlus Ace 6 (SM8750 "sun") kernel source tree:
#   make -C kernel KDIR=/path/to/android_kernel_oneplus_sm8750 ARCH=arm64 LLVM=1

KDIR ?= /root/workspace/android_kernel_oneplus_sm8750-oneplus-sm8750_b_16.0.0_ace_6

obj-m += kernelink.o

all:
	$(MAKE) -C $(KDIR) M=$(PWD) ARCH=arm64 LLVM=1 modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) ARCH=arm64 LLVM=1 clean
