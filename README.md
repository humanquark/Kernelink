# KernelInk 内核态 CPU 温控 (0.3.1-alpha)

KernelInk 是一个内核态 CPU 温控调节器 0.3.1-alpha。

目标：

- 用内核 delayed_work 采样物理 CPU 温区；
- 用每集群 `freq_qos` 的 `FREQ_QOS_MAX` 请求限制最高频率；
- 不修改 thermal trip、cooling、governor、CPU hotplug；
- 模块卸载自动释放所有 freq_qos 请求。

当前版本仅验证 OnePlus Ace 6 / SM8750（内核 6.6.118）接口路径。

## KSU WebUI

`webroot/index.html` 提供独立的黑色/蓝色液态玻璃界面：

- 温度墙滑块（70–105℃，写入 `/sys/kernel/kernelink/wall_c`，并保存到 `wall.conf` 供下次启动加载）；
- 当前 CPU 结温、目标/满频阈值、当前输出；
- 每集群 freq_qos 上限/比例；
- 诊断数据折叠区，一次复制 status / zones / clusters / 参数 / dmesg。

WebUI 通过 KernelSU / SukiSU 的 `webroot` 自动识别。

## 自动加载与启动保护

- `post-fs-data.sh` 为空操作，不在早期启动阶段 `insmod`。
- `service.sh` 在 `late_start` 中等待 thermal/cpufreq sysfs 就绪后再加载。
- 加载前写入 `.load_state` 的 `pending` 标记；`insmod` 返回后才写入 `ok`。
- 如果内核在模块 init 阶段崩溃，下次启动看到 `pending` 会改为 `blocked` 并跳过自动加载，避免无限启动循环。
- 需要重试时删除模块目录中的 `.load_state` 后重启；更新到新版本时旧版本的 blocked 状态不会被沿用。

## 6.6 / 6.12 兼容性

- 源码通过 `LINUX_VERSION_CODE` 适配两套 thermal API：
  - 6.6：`thermal_zone_get_num_trips()` / `thermal_zone_get_trip()`
  - 6.10+（含 6.12）：`thermal_zone_for_each_trip()`
  - 统一使用 `thermal_zone_device(tz)`，不直接访问 `struct thermal_zone_device` 内部字段。
- 可按目标内核构建，产物通过 `scripts/build-kernel.sh` 输出到 `dist/kernel/<kernelrelease>/kernelink.ko`；`service.sh` 优先加载与 `uname -r` 匹配的产物。
- 各厂商温区命名由 `scripts/discover-zones.sh` 扫描，并通过 `zones=` 传给模块；可用 `profiles/` 或 `zone_profile` 覆盖。
- 当前详细执行清单见 [docs/compat-6.6-6.12-plan.md](docs/compat-6.6-6.12-plan.md)。
- **仍需按内核分别构建，不存在单一全机型 `.ko`。**

## 启动循环与安全模式

- 检测条件：
  - 上一轮 `insmod` 没有完成（`.load_state` 为 pending）；
  - 10 分钟内累计 3 次成功加载后的快速重启；
  - 最近有加载记录且 boot reason 包含 panic/watchdog/oops/hard_reset。
- 触发后 `service.sh` 在加载内核模块前退出，并写入 `bootloop_detected` / `safe_next`；
- 同步修改 `module.prop` 的 `name`，追加 `［Bootloop detected］`；
- 普通 WebUI 功能全部隐藏，仅显示“下次启动时使用安全模式”按钮；
- 该按钮可切换安全模式开关。停用后下次启动尝试一次加载；如果失败，自动回到安全模式并重新显示卡面标记；
- 成功恢复时清除标记、历史和控制状态。

## 编译

```sh
make -C kernel KDIR=/path/to/android_kernel_oneplus_sm8750 ARCH=arm64 LLVM=1
```

加载示例：

```sh
insmod kernelink.ko wall_c=95
rmmod kernelink
```

自动加载由 `service.sh` 在 late_start 阶段执行。`post-fs-data.sh` 不再加载内核模块，避免早期 init 崩溃直接造成启动循环。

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


## 0.3.1-alpha

- 增加启动循环/强制重启检测：
  - 模块 init 未完成（.load_state pending）立即进入安全模式；
  - 10 分钟内 3 次快速启动（成功加载记录）进入安全模式；
  - boot reason 为 panic/watchdog/oops/hard_reset 且最近有加载记录时进入安全模式。
- 检测触发时：
  - 在 KernelSU 模块卡面名称追加 `［Bootloop detected］`；
  - 停止加载内核模块、温区扫描和其他功能；
  - WebUI 隐藏全部普通功能，仅保留“下次启动时使用安全模式”按钮。
- 安全模式按钮可切换启用/停用；停用后下次启动仅尝试一次恢复，失败会重新回到安全模式。
- 安全模式状态保存在模块目录：
  - `bootloop_detected`
  - `safe_next`
  - `boot_history`
- 新增 `tests/test-bootguard.sh` 回归测试。

## 0.3.0-alpha

- 6.6 / 6.12 thermal API 兼容层：不透明热区结构、trip 迭代、设备引用。
- 新增 `zones=` 模块参数；`service.sh` 扫描 `/sys/class/thermal` 并通过 profile 覆盖。
- 新增 `scripts/discover-zones.sh`、`profiles/` 机制和通用 CPU/回退温区识别。
- 新增 cpufreq policy 通知器，处理 policy 创建/移除，避免持有 policy 引用阻塞 CPU 离线。
- 移除 `freq_table` 强制要求，支持初始 `min == max`，每轮刷新 policy min/max，集群上限 16。
- 新增 `scripts/build-kernel.sh` 和 `docs/build-matrix.md`；按 `uname -r` 选择 `kernel/<release>/kernelink.ko`。
- 执行清单：[docs/compat-6.6-6.12-plan.md](docs/compat-6.6-6.12-plan.md)。

## 0.2.0-alpha

- 新增 KSU WebUI（黑色/蓝色液态玻璃，精简布局）：温度墙滑块、集群状态、诊断数据。
- 新增可写 sysfs `/sys/kernel/kernelink/wall_c`，运行时调整温度墙并持久化到 `wall.conf`；启动时由 `service.sh` 读取。
- `status` 增加 `wall_c`、`target_mc`、`knee_mc`、`interval_ms`，供 WebUI 实时展示。
- 模块加载仍由 `service.sh` 完成并保留启动失败保护。

## 0.1.0-alpha2 bug 修复

- 修复 `freq_qos_update_request()` 返回值判断：返回 `1` 表示成功应用但约束发生变化，之前被误判为失败，导致重复请求和警告。
- 修复热区对象生命周期：模块持有的 CPU thermal zone 现在通过 `get_device()` 固定引用，退出时 `put_device()`；避免热区动态注销后的 UAF。
- 修复 trip 读取：改用需要锁的导出接口 `thermal_zone_get_trip()`，不再无锁调用要求持有 `tz->lock` 的 `for_each_thermal_trip()`。
- 修复延迟工作退出竞态：使用原子 ready 标志；模块退出后工作函数不再重新排队。
- 扩大 CPU 温区发现范围：覆盖目标 OnePlus Ace 6/SM8750 的 `cpu-0-2-0`、`cpu-1-2-0`、`cpu-1-3-0`、`cpu-2-0-0` 等命名，不再只覆盖前两个子传感器。
- 修复温区添加失败/达到容量时错误读取上一温区 trip 的问题，并按 thermal_zone 设备去重。
- 修复 `min_scale` 大于 70 时温度到频率映射反向的问题，cap 到 70%。
- 初始化失败时释放已添加的温区和 freq_qos 请求。
- 每次控制按当前 `cpufreq_policy` 的 min/max 再次夹紧，避免系统 cooling/性能模式改变 policy 范围后送出越界请求。
- `/sys/kernel/kernelink/zones` 现在显示每个 CPU 温区的实时温度，而不是只显示全局最高温。
- 增加预热区/cpufreq 就绪等待与启动保护：模块加载移到 `service.sh`；`insmod` 期间写 `pending`，init 崩溃后下次启动自动阻止再次加载。恢复方式：删除模块目录中的 `.load_state` 后重启。
