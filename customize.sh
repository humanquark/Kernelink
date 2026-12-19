#!/system/bin/sh
# KernelSU / SukiSU installer for KernelInk
ui_print ""
ui_print "  KernelInk 内核态 CPU 温控 0.1.0-alpha2"
ui_print "  - 内核态延迟工作队列采样 + 每集群 freq_qos"
ui_print "  - 不修改 trip、governor、hotplug 或 PMIC"
ui_print "  - 延迟加载并带启动失败保护，卸载自动释放全部频率请求"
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
ui_print "  ✓ 安装完成，重启后生效"
