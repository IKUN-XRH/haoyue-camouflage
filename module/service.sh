#!/system/bin/sh
# 皓月 service
# 统一启动：KeyMint daemon/injector（自带延迟属性）+ 星盾/属性基线。
# 注意：不再调用“安装 APK”重试；不再设置 sys.boot_completed=0。
MODDIR=${0%/*}
STATE=/data/adb/device_shield
LOGDIR=/data/adb/device_spoof/logs
mkdir -p "$STATE" "$LOGDIR" 2>/dev/null
chmod 700 "$STATE" 2>/dev/null

# 应用隐藏配置兜底：若后端已经自行创建目录但还没有 config.json，则补入预设。
for hdir in /data/misc/hide_my_applist*; do
    [ -d "$hdir" ] || continue
    if [ ! -f "$hdir/config.json" ] && [ -f "$MODDIR/config/app-hide.json" ]; then
        cp -f "$MODDIR/config/app-hide.json" "$hdir/config.json" 2>/dev/null
        chown 1000:1000 "$hdir/config.json" 2>/dev/null
        chmod 600 "$hdir/config.json" 2>/dev/null
    fi
    chown 1000:1000 "$hdir" 2>/dev/null
    chmod 700 "$hdir" 2>/dev/null
    break
done

# 1) KeyMint：启动 keymint daemon 与 keystore2 injector；其 service.sh 已去掉 boot_completed=0。
if [ -f "$MODDIR/submodules/keymint/service.sh" ]; then
    (sh "$MODDIR/submodules/keymint/service.sh" >> "$LOGDIR/keymint-service.log" 2>&1) &
fi

# 2) 星盾守护（内部等待 sys.boot_completed=1，按配置运行 drm/隔离/清场）。
if [ -f "$MODDIR/bin/protect.sh" ]; then
    (sh "$MODDIR/bin/protect.sh" >> "$STATE/protect-launch.log" 2>&1) &
fi

# 3) Shamiko 兼容属性基线（内部等待 boot_completed + 30s）。
if [ -f "$MODDIR/bin/addons.sh" ]; then
    (sh "$MODDIR/bin/addons.sh" boot >> "$STATE/addons.log" 2>&1) &
fi

exit 0
