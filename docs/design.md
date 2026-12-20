# KernelInk 设计说明

当前发布：`0.3.3-alpha`。

加载阶段：`service.sh`（late_start）自动加载；`post-fs-data.sh` 只保留为空操作。

WebUI：`webroot/index.html`，KSU MIUIX 低饱和黑色界面，温度墙可写 `wall_c` sysfs 并持久化到 `wall.conf`。

## 目标

- 内核态 `delayed_work` 周期采样 CPU 物理温区；
- 通过每个 cpufreq policy 的 `freq_qos` `FREQ_QOS_MAX` 请求限制上限；满频/降温后释放模块自己的请求；
- 控制输出带每轮最大变化步长；
- 退出完整移除请求，不依赖用户态守护。

## 非目标

- 不修改 thermal trip 或厂商 thermal 配置；
- 不修改 governor、频率表、CPU hotplug；
- 不控制 PMIC、PLL 或时钟周期；
- 不直接解决其他模块的锁频，只让自己的 QoS 请求与系统取更严格值。

## v0.1 策略

默认值：

- `wall_c=95`
- `target_margin_c=5`：目标 90℃
- `knee_margin_c=8`：82℃ 以下请求满频
- `interval_ms=100`
- `max_step_pct=15`
- `min_scale=25`（alpha2 起限制在 1..70，保证温度映射单调）
- `startup_delay_ms=30000`

- 硬件控制基准：`policy->cpuinfo.min_freq` / `policy->cpuinfo.max_freq` 固定保存，绝不使用包含自身请求的 `policy->max` 作为基准；
- 温度映射：

- <= knee：100%
- knee 到 target：100% 线性降到 70%
- target 到 wall：70% 线性降到 min_scale
- >= wall：min_scale

每次采样对输出做 `max_step_pct` 限速，避免频率在最低/最高之间跳变。满频（<= knee）时释放 QOS 请求（`KI_CAP_RELEASE`），不做步进拖尾；温度下降后必须恢复，不能把历史自身上限保留为新的满频值。

## 后续版本

- v0.2：斜率前馈、回差、温区/策略统计；
- v0.3：Redmi Note 12 Turbo / SM7475 内核适配、按内核版本编译；
- v0.4：可选用户态只读监控，不参与实时控制。
