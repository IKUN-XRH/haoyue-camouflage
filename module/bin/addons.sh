#!/system/bin/sh
# Shamiko_Service property payload; fixed enabled in 4.0.
# No reference installer, promotional activity or unrelated module edits are run.
MODDIR=${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
STATE=${STATE:-/data/adb/device_shield}
umask 077
mkdir -p "$STATE" || exit 1
P="$STATE/protect.conf"
fail(){ echo "$*" >&2; exit 1; }
confirmed(){ [ "$1" = CONFIRM ] || fail '需要确认'; }
rp(){ "$RESET" "$@"; }
resolve_reset(){
 RESET=$(command -v resetprop 2>/dev/null)
 if [ -z "$RESET" ]; then
  for bin in /data/adb/magisk/resetprop /data/adb/ksu/bin/resetprop /data/adb/ap/bin/resetprop; do
   [ ! -x "$bin" ] || { RESET=$bin; break; }
  done
 fi
 [ -n "$RESET" ]
}
find_reset(){ resolve_reset || fail '缺少 resetprop，未执行属性修改'; }
boot_scope(){
 boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
 case "$boot" in ''|*[!a-zA-Z0-9-]*) fail '无法读取启动标识，未修改属性';; esac
 D="$STATE/addons/$boot"
 mkdir -p "$D" || fail '无法创建原值备份目录'
}
lock(){
 L="$STATE/addons.lock"
 if ! mkdir "$L" 2>/dev/null; then
  pid=$(cat "$L/pid" 2>/dev/null)
  case "$pid" in ''|*[!0-9]*) fail '属性任务正在初始化，请稍后重试';; esac
  kill -0 "$pid" 2>/dev/null && fail '已有属性任务执行中'
  rm -f "$L/pid"; rmdir "$L" 2>/dev/null; mkdir "$L" || fail '无法取得属性锁'
 fi
 echo $$ > "$L/pid"
 trap 'rm -f "$L/pid"; rmdir "$L" 2>/dev/null' EXIT
 trap 'exit 130' HUP INT TERM
}
result(){ printf '%s\n' "$2" > "$STATE/$1.result"; printf '%s: %s\n' "$1" "$2"; }
enabled(){ [ "$1" = shamiko ]; }
	set_enabled(){ [ "$1:$2" = shamiko:1 ] || fail 'OS1.0 固定开启环境基线校准'; : > "$STATE/shamiko.enabled"; }
prepare(){
 kind=$1; TABLE="$D/$kind.expected"
 : > "$TABLE.new" || return 1
 getprop > "$D/props.list" || return 1
 case "$kind" in
 shamiko)
  while IFS="$(printf '\t')" read -r key expected; do
   grep -Fq "[$key]:" "$D/props.list" || continue
   old=$(rp "$key") || return 1
   [ -z "$old" ] || printf '%s\t%s\n' "$key" "$expected" >> "$TABLE.new"
  done < "$MODDIR/config/shamiko.tsv"
  for key in ro.bootmode ro.boot.bootmode vendor.boot.bootmode; do
   grep -Fq "[$key]:" "$D/props.list" || continue
   old=$(rp "$key") || return 1
   case "$old" in *recovery*) printf '%s\tunknown\n' "$key" >> "$TABLE.new";; esac
  done;;
 esac
 mv "$TABLE.new" "$TABLE"
}
apply(){
 kind=$1
 echo '[1/4] 检查目标属性与模块冲突'
 for external in /data/adb/modules/Shamiko_Service; do
  case "$kind:${external##*/}" in shamiko:Shamiko_Service)
   if [ -d "$external" ] && [ ! -f "$external/disable" ] && [ ! -f "$external/remove" ]; then
    result "$kind" '存在同功能独立模块，请停用并重启后再试'; return 1
   fi;;
  esac
 done
 prepare "$kind" || { result "$kind" '读取或准备失败，未继续写入'; return 1; }
 if [ ! -s "$TABLE" ]; then
  result "$kind" '没有可处理的属性，本次未修改'; return 2
 fi
 mkdir -p "$D/$kind.before" "$D/$kind.absent" || return 1
 getprop > "$D/props.before" || return 1
 echo '[2/4] 备份每项原值后才允许写入'
 count=0; errors=0
 echo '[3/4] 应用属性并逐项回读'
 while IFS="$(printf '\t')" read -r key expected; do
  if grep -Fq "[$key]:" "$D/props.before"; then
   old=$(rp "$key") || { errors=$((errors+1)); continue; }
  else old=''; fi
  backup="$D/$kind.before/$key"
  if [ ! -f "$backup" ]; then
   printf '%s\n' "$old" > "$backup.new" && mv "$backup.new" "$backup" || { errors=$((errors+1)); continue; }
   grep -Fq "[$key]:" "$D/props.before" || : > "$D/$kind.absent/$key"
  fi
  if rp -n "$key" "$expected" && actual=$(rp "$key") && [ "$actual" = "$expected" ]; then
   count=$((count+1)); echo "通过：$key"
  else errors=$((errors+1)); echo "失败：$key"; fi
 done < "$TABLE"
 echo '[4/4] 汇总回读结果'
 [ "$errors" = 0 ] || { result "$kind" "部分失败：通过 $count 项，失败 $errors 项；原值备份保留"; return 1; }
 result "$kind" "属性回读通过 · $count 项"
}
restore(){
 kind=$1; errors=0; count=0
 for backup in "$D/$kind.before/"*; do
  [ -f "$backup" ] || continue
  key=${backup##*/}; old=$(cat "$backup")
  if [ -f "$D/$kind.absent/$key" ]; then
   rp --delete "$key" && actual=$(getprop "$key") && [ -z "$actual" ]
  else
   rp -n "$key" "$old" && actual=$(rp "$key") && [ "$actual" = "$old" ]
  fi
  if [ "$?" = 0 ]; then
   rm -f "$backup" "$D/$kind.absent/$key"; count=$((count+1))
  else errors=$((errors+1)); fi
 done
 [ "$errors" = 0 ] || { result "$kind" "恢复失败 $errors 项，备份保留"; return 1; }
 rm -f "$D/$kind.expected"
 result "$kind" "已关闭 · 恢复 $count 项；重启可恢复原生属性"
}
status(){
 for kind in shamiko; do
  enabled "$kind" && on=1 || on=0
  if [ "$kind" = shamiko ]; then echo "shamiko=$on"; fi
  message=$(cat "$STATE/$kind.result" 2>/dev/null)
  if [ "$on" = 1 ] && [ -s "$D/$kind.expected" ] && [ -n "$RESET" ]; then
   errors=0; total=0
   while IFS="$(printf '\t')" read -r key expected; do
    total=$((total+1)); actual=$(rp "$key") || errors=$((errors+1))
    [ "$actual" = "$expected" ] || errors=$((errors+1))
   done < "$D/$kind.expected"
   if [ "$errors" = 0 ]; then message="当前属性回读通过 · $total 项"; else message='当前回读不一致 · 请重新执行并检查冲突'; fi
  elif [ "$on" = 1 ] && [ ! -f "$D/$kind.expected" ]; then message='已启用 · 等待本次启动应用'; fi
  printf '%s_result=%s\n' "$kind" "${message:-尚无执行记录}"
 done
}
case "$1" in
 addon-status)
  boot_scope
  resolve_reset || true
  status; exit;;
 boot)
  while [ "$(getprop sys.boot_completed)" != 1 ]; do
   [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ] || exit 0
   sleep 3
  done
  sleep 30
  [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ] || exit 0
  find_reset; boot_scope; lock
  errors=0
  for kind in shamiko; do
   if enabled "$kind"; then apply "$kind"; code=$?; [ "$code" != 1 ] || errors=$((errors+1)); fi
  done
  [ "$errors" = 0 ]; exit $?;;
 shamiko-apply)
  confirmed "$2"; find_reset; boot_scope; lock
  apply shamiko; code=$?
  [ "$code" = 0 ] || exit "$code"
  set_enabled shamiko 1 || fail '开机配置保存失败'
  echo '补全已核对；已启用后续开机应用。';;
 shamiko-undo) fail '4.0 中 Shamiko_Service 固定开启';;
 restore-all)
  find_reset; boot_scope; lock
  errors=0
  for kind in shamiko; do restore "$kind" || errors=$((errors+1)); done
  [ "$errors" = 0 ];;
 *) fail '未知附加模块操作';;
esac
