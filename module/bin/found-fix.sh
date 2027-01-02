#!/system/bin/sh
# Execute the supplied four-property script with backup and verified results.
[ "$1" = CONFIRM ] || { echo '需要确认操作';exit 1; }
[ "$(id -u)" = 0 ] || { echo '需要Root权限';exit 1; }
umask 077
BACKUP="$STATE/found-backup-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$BACKUP" || { echo '无法创建原值备份';exit 1; }
KEYS='persist.logd.size persist.logd.size.crash persist.logd.size.system persist.logd.size.main'
echo '[1/4] 读取并保存四项原值'
for key in $KEYS;do
 value=$(getprop "$key" 2>&1);rc=$?
 [ "$rc" = 0 ] || { echo "读取失败：$key $value";exit 1; }
 printf '%s\n' "$value" > "$BACKUP/$key" || exit 1
done
echo "原值备份：$BACKUP"
failures=0;handled=0
setprop(){
 case "$1" in persist.logd.size|persist.logd.size.crash|persist.logd.size.system|persist.logd.size.main) :;; *) echo '脚本属性不在允许范围';failures=$((failures+1));return 1;;esac
 [ "$#" = 2 ] && [ -z "$2" ] || { echo '脚本操作参数不符合预期';failures=$((failures+1));return 1; }
 handled=$((handled+1))
 if command setprop "$1" "$2";then echo "已请求清空：$1";else echo "写入失败：$1";failures=$((failures+1));fi
}
echo '[2/4] 执行提供的Found属性脚本'
. "$MODDIR/lib/found-property.sh"
[ "$handled" = 4 ] || { echo "脚本实际调用次数异常：$handled";failures=$((failures+1)); }
echo '[3/4] 回读四项属性'
for key in $KEYS;do
 value=$(getprop "$key" 2>&1);rc=$?
 if [ "$rc" = 0 ] && [ -z "$value" ];then echo "回读通过：$key=<空>";else echo "回读失败：$key=$value";failures=$((failures+1));fi
done
if [ "$failures" != 0 ];then echo "[4/4] 存在 $failures 项失败，请查看日志；原值备份已保留。";exit 1;fi
echo '[4/4] 四项属性已清空并回读通过。请重新运行检测工具确认Found提示。'
