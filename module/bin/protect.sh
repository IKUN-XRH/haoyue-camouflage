#!/system/bin/sh
MODDIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
STATE=${STATE:-/data/adb/device_shield}
export MODDIR STATE
umask 077
mkdir -p "$STATE"
[ -f "$STATE/protect.conf" ] || cp "$MODDIR/config/protect.conf" "$STATE/protect.conf"
log(){ printf '[%s] %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$STATE/protect.log"; }
restore_device(){
 if [ -f "$STATE/persist.mode" ];then
  mode=$(cat "$STATE/persist.mode")
  case "$mode" in ''|*[!0-7]*) log '恢复权限失败：备份格式错误';return 1;;esac
  if chmod "$mode" /mnt/vendor/persist/data;then rm -f "$STATE/persist.mode";log '设备标记隔离已恢复原权限';echo restored > "$STATE/device.result";else log '设备权限恢复失败，保留备份';echo restore_failed > "$STATE/device.result";fi
 fi
}
reset_drm(){
 setprop persist.vendor.wvid ''
 for d in /proc/[0-9]*;do
  grep -q 'XX_DRM_[AB]_' "$d/maps" 2>/dev/null || continue
  cmd=""
 IFS= read -r -d '' cmd 2>/dev/null < "$d/cmdline" || true
  case "$cmd" in *android.hardware.drm*widevine*|*mediadrmserver*) kill "${d##*/}" 2>/dev/null;;esac
 done
 for f in /data/local/tmp/XX_DRM_[AB]_*.so;do [ ! -f "$f" ] || rm -f "$f";done
 echo '等待DRM服务重新启动' > "$STATE/drm.result"
}
if [ "$1" = restore ];then restore_device;reset_drm;exit;fi
boot_now=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
if ! mkdir "$STATE/protect.lock" 2>/dev/null;then
 p=$(cat "$STATE/protect.lock/pid" 2>/dev/null)
 lboot=$(cat "$STATE/protect.lock/boot" 2>/dev/null)
 # A lock from a previous boot is stale even when its PID happens to be
 # reused by this very process. Never let that make the daemon skip startup.
 if [ -n "$boot_now" ] && [ "$lboot" = "$boot_now" ];then
  case "$p" in ''|*[!0-9]*) :;; *)
   if [ "$p" != "$$" ] && [ -r "/proc/$p/cmdline" ] && tr '\000' ' ' < "/proc/$p/cmdline" | grep -Fq "$MODDIR/bin/protect.sh";then exit 0;fi;;
  esac
 fi
 rm -f "$STATE/protect.lock/pid" "$STATE/protect.lock/boot";rmdir "$STATE/protect.lock" 2>/dev/null;mkdir "$STATE/protect.lock" || exit 1
fi
echo $$ > "$STATE/protect.lock/pid"
printf '%s\n' "$boot_now" > "$STATE/protect.lock/boot"
finish(){ restore_device;reset_drm;rm -f "$STATE/protect.heartbeat" "$STATE/protect.lock/pid" "$STATE/protect.lock/boot";rmdir "$STATE/protect.lock" 2>/dev/null; }
trap 'exit 0' INT TERM HUP
trap finish EXIT
restore_device
while [ "$(getprop sys.boot_completed)" != 1 ];do sleep 3;done
previous='';last_scheme='';last_drm='';last_kill='';cycle=0;next_drm=0
log '星盾守护启动；DRM、设备隔离、Kill逐项记录实际结果'
while [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ];do
 date +%s > "$STATE/protect.heartbeat"
 drm=$(sed -n 's/^drm=//p' "$STATE/protect.conf")
 device=$(sed -n 's/^device=//p' "$STATE/protect.conf")
 kill_on=$(sed -n 's/^kill=//p' "$STATE/protect.conf")
 scheme=$(sed -n 's/^scheme=//p' "$STATE/protect.conf");case "$scheme" in A|B) :;; *) scheme=A;;esac
 running=''
 while IFS="$(printf '\t')" read -r pkg rest;do
  pidof "$pkg" >/dev/null 2>&1 && running="$running $pkg"
 done < "$MODDIR/config/games.tsv"
 if [ -n "$running" ] && [ "$device" = 1 ] && [ ! -d /mnt/vendor/nvdata ] && [ -d /mnt/vendor/persist/data ] && [ ! -L /mnt/vendor/persist/data ];then
  if [ ! -f "$STATE/persist.mode" ];then
   mode=$(stat -c %a /mnt/vendor/persist/data 2>/dev/null)
   case "$mode" in ''|*[!0-7]*) log '无法读取原权限，跳过设备标记隔离';;
    *) if printf '%s\n' "$mode" > "$STATE/persist.mode";then
     if chmod 000 /mnt/vendor/persist/data;then echo applied > "$STATE/device.result";log '已应用设备标记隔离（系统persist目录权限）';else log '设备标记隔离失败';restore_device;fi
    fi;;esac
  fi
 else restore_device
  if [ -f "$STATE/persist.mode" ];then echo restore_failed > "$STATE/device.result";elif [ "$device" != 1 ];then echo disabled > "$STATE/device.result";elif [ -d /mnt/vendor/nvdata ];then echo skipped_nvdata > "$STATE/device.result";elif [ ! -d /mnt/vendor/persist/data ];then echo path_missing > "$STATE/device.result";else echo idle > "$STATE/device.result";fi
 fi
 if [ -n "$running" ] && { [ "$running" != "$previous" ] || [ "$last_kill" != "$kill_on" ]; } && [ "$kill_on" = 1 ];then
  stopped=0;failed=0
  while IFS= read -r pkg;do
   pkg=${pkg%"$(printf '\r')"}
   case "$pkg" in bin.mt.plus|bin.mt.plus.canary|bin.mt.termex|me.bmax.apatch|github.ColdAsSunny.Kernel|mi.yuki.folk|me.yuki.folk|me.weishu.kernelsu|com.sukisu.ultra|com.qytools) :;; *) continue;;esac
   pm path "$pkg" 2>/dev/null | grep -q '^package:' || continue
   ( am force-stop "$pkg";echo $? > "$STATE/kill.rc" ) 2>&1 | tee "$STATE/kill.one" >/dev/null
   if [ "$(cat "$STATE/kill.rc")" = 0 ];then
    if grep -qi 'error\|exception\|unknown package' "$STATE/kill.one";then failed=$((failed+1));else stopped=$((stopped+1));fi
   else failed=$((failed+1));fi
  done < "$MODDIR/config/kill.list"
  echo "requested=$stopped failures=$failed" > "$STATE/kill.result"
  log "进程收束完成：$running，停止请求成功=$stopped 失败=$failed"
 fi
 if [ "$last_drm" != "$drm" ] || [ "$last_scheme" != "$scheme" ];then
  reset_drm;last_drm=$drm;last_scheme=$scheme;next_drm=0
  log "DRM配置：开关=$drm 方案=$scheme"
 elif [ "$drm" = 1 ] && [ "$(date +%s)" -ge "$next_drm" ];then
  next_drm=$(( $(date +%s) + 20 ))
  value=$(cat "$STATE/drmid" 2>/dev/null)
  if echo "$value" | grep -qE '^[0-9a-f]{64}$';then
   if setprop persist.vendor.wvid "$value" && [ "$(getprop persist.vendor.wvid)" = "$value" ];then
    sh "$MODDIR/bin/drm.sh" "$scheme" >> "$STATE/protect.log" 2>&1
   else echo property_write_failed > "$STATE/drm.result";log 'DRM属性写入/回读失败';fi
  else log 'DRM ID格式无效，未注入';fi
 fi
 previous=$running;last_kill=$kill_on;cycle=$((cycle+1))
 [ "$(wc -c < "$STATE/protect.log")" -lt 262144 ] || { tail -n 400 "$STATE/protect.log" > "$STATE/protect.log.new";mv "$STATE/protect.log.new" "$STATE/protect.log"; }
 sleep 5
done
