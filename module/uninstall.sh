#!/system/bin/sh
# 统一模块卸载：恢复星盾 persist 权限/属性，停止 KeyMint daemon，保留用户 Keybox/应用隐藏/星盾配置。
MODDIR=${0%/*}
STATE=/data/adb/device_shield

# 1) 停止星盾守护并恢复 persist 权限/DRM 足迹
p=$(cat "$STATE/protect.lock/pid" 2>/dev/null)
case "$p" in ''|*[!0-9]*) :;; *)
    if [ -r "/proc/$p/cmdline" ] && tr '\000' ' ' < "/proc/$p/cmdline" | grep -Fq "$MODDIR/bin/protect.sh"; then
        kill "$p" 2>/dev/null; sleep 1
    fi
    ;;
esac
if [ -f "$MODDIR/bin/protect.sh" ]; then sh "$MODDIR/bin/protect.sh" restore >/dev/null 2>&1; fi
sed -i 's/^drm=.*/drm=0/' "$STATE/protect.conf" 2>/dev/null
if [ -f "$MODDIR/bin/protect.sh" ]; then sh "$MODDIR/bin/protect.sh" restore >/dev/null 2>&1; fi

# 2) 恢复 Shamiko 基线备份，移除全局机型状态
if [ -f "$MODDIR/bin/addons.sh" ]; then sh "$MODDIR/bin/addons.sh" restore-all >/dev/null 2>&1; fi
rm -f "$STATE/global.prop" "$STATE/model.selected" "$STATE/apk-install.pending"

# 3) 停止 KeyMint daemon 并清理热重启标记；保留 /data/adb/key 与 /data/misc/keystore/key（用户 Keybox/配置）
for f in /data/adb/key/keymint-daemon.pid /data/adb/key/injector-daemon.pid; do
    [ -f "$f" ] || continue
    pid=$(cat "$f" 2>/dev/null)
    case "$pid" in ''|*[!0-9]*) :;; *) kill "$pid" 2>/dev/null ;; esac
    rm -f "$f"
done
rm -f /data/adb/key/restart.keymint /data/adb/key/restart.injector /data/adb/key/restart.all /data/adb/key/injector.payload

# 4) 移除本模块的运行配置/日志；保留 /data/adb/device_shield、应用隐藏配置、KeyMint Keybox
rm -rf /data/adb/device_spoof
echo "皓月 已卸载；请重启恢复原生属性/DRM。Keybox 与星盾/应用隐藏配置已保留。"
