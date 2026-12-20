# KernelInk 6.6 / 6.12 全机型适配计划

> 基线：KernelInk 0.2.0-alpha（OnePlus Ace 6 / SM8750 / 6.6.118 单内核验证版）
>
> 状态：执行中。每完成一项在本文件打勾；设备验证项需要对应内核源码和真机。
>
> 执行版本：`0.3.3-alpha`（基线 `0.2.0-alpha`；`0.3.2-alpha` 为上一阶段）。

## 当前执行状态（0.3.0-alpha）

- Phase 1：源码兼容层完成；6.6 `W=1` 编译 + modpost 通过；6.12 使用最小 arm64
  config 生成 vmlinux/Module.symvers 后编译 + modpost 通过。真机 6.12 仍待验证。
- Phase 2：`zones` 参数、用户态扫描、profile 覆盖、通用 CPU/回退识别、诊断与
  WebUI 温区来源展示已完成；真实厂商 sysfs 和真机验证待补。
- Phase 3：`freq_table` 移除、动态 policy 范围、集群上限 16、`min==max`、
  cpufreq policy 通知器、离线/0 值/热区失败处理已完成；6.12 生命周期真机待测。
- Phase 4：单内核构建脚本、`uname -r` 制品选择、构建矩阵文档已完成；多机型
  正式产物和逐产物验证待补。
- Phase 5：启动循环/强制重启检测、卡面标记、安全模式和 WebUI 安全开关已完成；
  自动化测试覆盖 init pending、快速启动计数、panic boot reason、安全开关与恢复。
  真机 panic/watchdog/hard_reset 路径待验证。

## 目标

- 同一份源码按 6.6 与 6.12 内核分别构建；
- 不再依赖单台机型的温区硬编码；
- 提供可发现的温区列表、profile、诊断和降级路径；
- 不在没有对应内核源码/真机验证时宣称“全机型可用”。

## 兼容性结论

- 基线 `0.2.0-alpha` 的 `.ko` 仅匹配：
  - `6.6.118-android15-8-g9bc34d5b0c79-abogki537459655-4k`
- 6.12 的 API 变化：
  - `struct thermal_zone_device` 不透明，不能访问 `tz->device`；
  - `thermal_zone_get_num_trips()` / `thermal_zone_get_trip()` 已移除；
  - 6.10+ 提供 `thermal_zone_for_each_trip()`；
  - `thermal_zone_device()` 获取 device 引用。
- 不能发布单一 `.ko` 支持所有 6.6/6.12 机型，必须按内核 `vermagic` 构建。

---

## Phase 1：6.6/6.12 API 兼容层

目标：同一份源码可以针对 6.6 和 6.12 编译。

- [x] 增加 `linux/version.h` 与版本宏。
- [x] 所有 `tz->device` 改为 `thermal_zone_device()`。
- [x] 6.10+ 使用 `thermal_zone_for_each_trip()`。
- [x] 6.6 使用旧的 `thermal_zone_get_num_trips()` / `thermal_zone_get_trip()`。
- [x] 提供 `KERNELINK_USE_LEGACY_TRIP_API` 编译开关。
- [x] 验证 6.6 与 6.12 的编译接口。
- [x] 验证 `modpost` 无未解析符号。

**验收**：两棵内核源码树均无编译错误，无 6.12 已移除符号引用。

> 进度：6.6 编译通过（W=1，无未解析符号）；6.12 使用最小 arm64 配置
> 生成 vmlinux/Module.symvers 后，模块编译 + modpost 通过。该验证只证明接口兼容，
> 不等于 6.12 真机/Android GKI KMI 已验证。

## Phase 2：温区抽象与全机型发现

目标：不再依赖硬编码的 SoC 温区名字。

- [x] 增加 `zones` 模块参数。
- [x] 显式列表模式绕过 `cpu_therm` 硬编码过滤。
- [x] `service.sh` 增加 `/sys/class/thermal` 扫描。
- [x] 增加通用 CPU 温区识别。
- [x] 增加 `profiles/` 机型 profile 机制。
- [x] profile 优先级：显式配置 > 通用扫描 > 旧自动猜测。
- [x] 诊断中输出全部温区、类型/温度、选中温区、排除温区、来源。
- [x] WebUI 显示温区来源与数量。
- [x] 以 fixtures 覆盖 Qualcomm/MediaTek/Exynos/generic 命名。
- [ ] 真机验证至少 6.6 Qualcomm、6.6/6.12 MediaTek、6.6/6.12 Exynos、6.12 GKI、未知设备显式列表。

> 已实现通用扫描和显式 profile 覆盖；还缺各厂商真机 sysfs 样本与真机加载验证。

## Phase 3：全机型控制层适配

- [x] 移除 `policy->freq_table` 强制要求。
- [x] 支持初始 `min == max` 的 policy。
- [x] 增加 policy min/max 动态刷新。
- [x] 增加 CPU hotplug / policy 变化处理。
- [x] 支持 `KI_MAX_CLUSTERS=16`。
- [x] 处理 CPU 离线、policy 0 值、热区暂时不可读。
- [x] 处理没有合法 CPU 温区的降级模式。
- [ ] 验证 6.12 cpufreq policy 生命周期。

> 已增加 CPUFREQ_POLICY_NOTIFIER 处理 CREATE/REMOVE；仍需 6.12 生命周期实机测试。
- [ ] 真机验证加载、控制、rmmod 和重启。

## Phase 4：构建矩阵与发布

- [x] 新增构建矩阵配置。
- [ ] 生成每个 `vermagic` 对应的 `.ko`。
- [x] `service.sh` 按内核版本选择对应 `.ko`。
- [ ] 生成多个 release artifact，而不是一个全机型二进制。
- [ ] 每个 artifact 记录 kernel version、vermagic、适用 SoC/机型、sha256、profile。
- [x] 更新 README：单源码、按内核构建。

---

## 验证与风险

- 6.12 源码/真机当前未在工作区，涉及 6.12 的运行验证必须补环境。
- 6.12 vendor 可能回移植 API；使用构建宏覆盖实际接口。
- Android GKI KMI 可能限制符号；需对每个目标内核检查 `Module.symvers`。
- 同名温区：`thermal_zone_get_zone_by_name()` 对同名类型返回 `-EEXIST`；profile/扫描需标记。
- 模块签名、vermagic、modversions 必须匹配；不同内核不能共用 `.ko`。


## Phase 5：启动循环 / 强制重启检测与安全模式

- [x] `.load_state pending` 检测未完成的模块 init。
- [x] 10 分钟内 3 次快速启动历史检测。
- [x] boot reason panic/watchdog/oops/hard_reset 检测。
- [x] 检测时在 `module.prop` 的 `name` 追加 `［Bootloop detected］`。
- [x] 检测时跳过所有模块功能，不加载内核模块。
- [x] WebUI 隐藏普通功能，只显示“下次启动时使用安全模式”按钮。
- [x] 按钮可切换安全模式；停用后下一轮尝试一次恢复，失败自动回到安全模式。
- [x] 成功恢复时清除标记、历史和控制状态。
- [x] 新增 `tests/test-bootguard.sh` 回归测试。
- [ ] 真机验证 init panic、watchdog、hard_reset 和人工重启路径。


## Phase 6：0.3.1 GKI KMI 热修复

- [x] 6.6 使用公开热区结构 `device` 字段，避免非 KMI 符号 `thermal_zone_device`。
- [x] 6.10+ 继续使用 `thermal_zone_device()`。
- [x] 移除 `thermal_zone_device_type` 依赖，温区名称使用固定长度缓冲区。
- [x] 增加 `scripts/check-kmi.py` 并在构建时检查 GKI KMI。
- [x] 修复 `ki_zone_count++` 重复递增。
- [x] 增加 `load_error.txt` 和 WebUI 加载失败原因。
- [x] 6.6 目标内核构建 + GKI KMI 检查通过。
- [ ] 真机 6.6 GKI 安装/加载/重启复测。

## Phase 7：5.x 内核兼容

- [x] 5.x 使用公开 `struct thermal_zone_device.device`，不引用 `thermal_zone_device()` 函数。
- [x] 5.x 没有公开 trip getter 时关闭 trip 读取，不引用 `thermal_zone_get_num_trips`/`thermal_zone_get_trip`。
- [x] 5.x 不引用 `thermal_zone_get_num_trips`/`thermal_zone_get_trip`/`thermal_zone_for_each_trip`。
- [x] 5.x 不引用 `thermal_zone_device_type`。
- [x] 5.10/5.15 上游源码对象编译通过。
- [ ] 目标厂商 5.x 内核树构建和 KMI 检查。
- [ ] 5.x 真机加载和控制验证。

## Phase 8：0.3.3 频率上限自引用修复

- [x] 确认根因：模块把已包含自身 `FREQ_QOS_MAX` 请求的 `policy->max` 当成硬件上限，形成不可恢复的降频反馈环。
- [x] 为每个 cluster 固定保存 `policy->cpuinfo.min_freq/max_freq`，控制计算不再读取 `policy->max` 作为基准。
- [x] 创建 QOS 请求时使用无限制值 `FREQ_QOS_MAX_DEFAULT_VALUE`；满频或温度低于 knee 时释放模块自己的请求。
- [x] 温度下降后立即释放上限，不做步进拖尾；步进限制改用固定硬件范围，避免范围随自身请求缩小。
- [x] `policy->min` 仅作为外部最小频率约束，模块不请求低于它；cpuinfo 范围非法时安全释放。
- [x] `clusters` 增加 `hw_min`、`hw_max`、`cap`、`effective_max`，WebUI 显示当前有效/硬件上限并兼容旧字段。
- [x] 新增 `tests/test-freq-math.sh`，覆盖满频释放、外部抬高上限、重复更新不棘轮、降温释放、外部 min 让位和非法范围。
- [x] 6.6 目标内核编译、modpost、GKI KMI 检查通过。
- [x] WebUI 改为更小圆角、更紧间距、更粗字重和更厚重深灰卡面的 MIUIX 风格，移除卡片阴影。
- [ ] 真机验证 idle 时 `cap=release`、Scene 抬高上限可保持、超过 knee 限频、降温自动释放。
- [ ] 真机重复三轮限制/释放，确认无 960/1017 MHz 类残留上限。
- [ ] 6.12 Android GKI 和 5.x 目标厂商内核 KMI 验证。
