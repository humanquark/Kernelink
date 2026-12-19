# KernelInk 内核态 CPU 温控 (0.1.0-alpha)

KernelInk 是一个内核态 CPU 温控调节器 0.1.0-alpha。

目标：

- 用内核 delayed_work 采样物理 CPU 温区；
- 用每集群 `freq_qos` 的 `FREQ_QOS_MAX` 请求限制最高频率；
- 不修改 thermal trip、cooling、governor、CPU hotplug；
- 模块卸载自动释放所有 freq_qos 请求。

当前版本仅验证 OnePlus Ace 6 / SM8750（内核 6.6.118）接口路径。

## 编译

```sh
make -C kernel KDIR=/path/to/android_kernel_oneplus_sm8750 ARCH=arm64 LLVM=1
```

加载示例：

```sh
insmod kernelink.ko wall_c=95
rmmod kernelink
```

## 安全边界

- 不控制 PMIC、PLL 或时钟周期；
- 只维护本模块的 `freq_qos` 请求；
- 系统 cooling/msm_performance 等仍可叠加更低限制；
- 模块退出时必须完整移除请求。

## 0.1.0-alpha 新增

- 增加只读 sysfs 快照：`/sys/kernel/kernelink/status`、`zones`、`clusters`。
- 温区发现同时读取 physical CPU 温区的 passive trip 摘要，供诊断；
- 每个 cpufreq policy 独立维护 `FREQ_QOS_MAX` 请求，卸载时在锁保护下移除；
- 保持无 trip/governor/hotplug/PMIC 修改的安全边界；
- 仍为单内核版本 alpha（OnePlus Ace 6 / SM8750 / 6.6.118）。
