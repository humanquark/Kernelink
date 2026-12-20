#!/system/bin/sh
# KernelSU / SukiSU installer for KernelInk
ui_print ""
ui_print "  KernelInk 内核态 CPU 温控 0.3.1-alpha"
ui_print "  - 内核态延迟工作队列采样 + 每集群 freq_qos"
ui_print "  - 不修改 trip、governor、hotplug 或 PMIC"
ui_print "  - 延迟加载并带启动失败保护，卸载自动释放全部频率请求"
ui_print "  - KSU WebUI：黑色/蓝色液态玻璃；温度墙滑块与诊断数据"
ui_print "  - 6.6/6.12 thermal API 兼容；通用温区扫描与 profiles"
ui_print "  - 启动循环/强制重启检测；安全模式与 WebUI 安全开关"
ui_print ""
if [ -f "$MODPATH/post-fs-data.sh" ]; then
  chmod 0755 "$MODPATH/post-fs-data.sh" 2>/dev/null
fi
if [ -f "$MODPATH/service.sh" ]; then
  chmod 0755 "$MODPATH/service.sh" 2>/dev/null
fi
if [ -f "$MODPATH/uninstall.sh" ]; then
  chmod 0755 "$MODPATH/uninstall.sh" 2>/dev/null
fi
if [ -f "$MODPATH/scripts/discover-zones.sh" ]; then
  chmod 0755 "$MODPATH/scripts/discover-zones.sh" 2>/dev/null
fi
ui_print "  ✓ 安装完成，重启后生效"
