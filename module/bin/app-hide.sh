#!/system/bin/sh
# 应用隐藏配置迁移（后端无管理器）。Never source another module's scripts.
# No manager-private mirror or undocumented Binder/content-provider calls.
umask 077
MODDIR=${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
DATA_ROOT=${APP_HIDE_DATA_ROOT:-/data}
STATE=${STATE:-$DATA_ROOT/adb/device_shield}
SOURCE="$MODDIR/config/app-hide.json"
SOURCE_SHA=eb642221984ba709d93c2c127dff08a7a5914e954501985eb1509b85a5a67730
# Verified against the backend config schema constructors: const/16 95.
SOURCE_CONFIG_VERSION=95
SUPPORTED_CONFIG_VERSION=95
MODULE="$MODDIR"
if [ "$DATA_ROOT" = /data ]; then
 EXPORT_ROOT=${APP_HIDE_EXPORT_ROOT:-/storage/emulated/0}
else
 # Fixture mode never exports into the device's actual shared storage.
 EXPORT_ROOT=${APP_HIDE_EXPORT_ROOT:-$DATA_ROOT/storage/emulated/0}
fi
STAGED= ROLLBACK_TMP= MARKER_TMP= OWN_LOCK=0
fail() { echo "错误：$*" >&2; exit 1; }
canonical_dir() { [ -d "$1" ] && [ ! -L "$1" ] && [ "$(readlink -f "$1")" = "$1" ]; }
canonical_file() { [ -f "$1" ] && [ ! -L "$1" ] && [ "$(readlink -f "$1")" = "$1" ]; }
hash_file() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }
cleanup() {
 [ -z "$STAGED" ] || rm -f "$STAGED"
 [ -z "$ROLLBACK_TMP" ] || rm -f "$ROLLBACK_TMP"
 [ -z "$MARKER_TMP" ] || rm -f "$MARKER_TMP"
 if [ "$OWN_LOCK" = 1 ]; then rmdir "$STATE/app-hide.lock" 2>/dev/null; fi
 :
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
validate_source() {
 canonical_file "$SOURCE" && [ "$(hash_file "$SOURCE")" = "$SOURCE_SHA" ] || fail '内置应用隐藏配置缺失或校验失败，未写入任何配置'
 grep -q '"configVersion"[[:space:]]*:[[:space:]]*95[[:space:]]*[,}]' "$SOURCE" || fail '内置应用隐藏配置版本与已验证的 schema 95 不匹配，未写入配置'
}
prepare_state() {
 canonical_dir "$DATA_ROOT" || fail '数据根目录不存在或经过符号链接'
 case "$STATE" in /*) :;; *) fail '状态目录必须使用绝对路径';; esac
 if [ ! -e "$STATE" ] && [ ! -L "$STATE" ]; then
  canonical_dir "${STATE%/*}" || fail '状态目录的父目录不存在或经过符号链接'
  mkdir "$STATE" || fail '无法创建状态目录'
 fi
 canonical_dir "$STATE" || fail '状态目录不安全'
 mkdir "$STATE/app-hide.lock" 2>/dev/null || fail "另一个应用隐藏任务正在运行；若上次被强制终止，请确认后移除空锁目录 $STATE/app-hide.lock"
 OWN_LOCK=1
}
detect_config() {
 MODULE_OK=0 VERSION_OK=0 COUNT=0 UNSAFE=0 TARGET_DIR= TARGET=
 if canonical_dir "$MODULE" && canonical_file "$MODULE/module.prop" &&
    grep -qx 'id=device_spoof' "$MODULE/module.prop" &&
    [ ! -e "$MODULE/disable" ] && [ ! -L "$MODULE/disable" ] &&
    [ ! -e "$MODULE/remove" ] && [ ! -L "$MODULE/remove" ]; then
  MODULE_OK=1
  # 统一模块自身即应用隐藏后端；无需额外模块。
  VERSION_OK=1
 fi
 # The supplied installer randomizes the old fixed directory. Its presence
 # is an unsupported or incomplete migration, never an invitation to guess.
 if [ -e "$DATA_ROOT/misc/hide_my_applist" ] || [ -L "$DATA_ROOT/misc/hide_my_applist" ]; then UNSAFE=1; fi
 for d in "$DATA_ROOT"/misc/hide_my_applist_*; do
  [ -e "$d" ] || [ -L "$d" ] || continue
  COUNT=$((COUNT+1))
  if canonical_dir "$d" && canonical_file "$d/config.json" && [ -s "$d/config.json" ]; then
   TARGET_DIR=$d
   TARGET="$d/config.json"
  else
   UNSAFE=1
  fi
 done
 [ "$MODULE_OK:$VERSION_OK:$COUNT:$UNSAFE" = 1:1:1:0 ]
}
export_json() {
 # Resolve only the shared-storage root; links below it are rejected.
 if [ ! -d "$EXPORT_ROOT" ]; then
  if [ "$DATA_ROOT" = /data ]; then
   echo '共享存储尚未就绪，无法导出配置' >&2; return 1
  fi
  mkdir -p "$EXPORT_ROOT" || return 1
 fi
 EXPORT_BASE=$(readlink -f "$EXPORT_ROOT")
 [ -n "$EXPORT_BASE" ] && canonical_dir "$EXPORT_BASE" || return 1
 EXPORT_FILE="$EXPORT_BASE/app-hide-config.json"
 if [ -e "$EXPORT_FILE" ] || [ -L "$EXPORT_FILE" ]; then
  canonical_file "$EXPORT_FILE" || { echo '导出目标不是普通文件，未覆盖' >&2; return 1; }
  # Preserve an existing export before replacing it.
  BACKUP_EXPORT="$STATE/app-hide-export.before.$(date +%Y%m%d-%H%M%S).$$.json"
  [ ! -e "$BACKUP_EXPORT" ] && [ ! -L "$BACKUP_EXPORT" ] || return 1
  cp -p "$EXPORT_FILE" "$BACKUP_EXPORT" && cmp -s "$EXPORT_FILE" "$BACKUP_EXPORT" || return 1
 fi
 STAGED="$EXPORT_BASE/.app-hide-export.$$.tmp"
 (set -C; : > "$STAGED") 2>/dev/null || { STAGED=; return 1; }
 cat "$SOURCE" > "$STAGED" && cmp -s "$SOURCE" "$STAGED" && chmod 644 "$STAGED" || return 1
 mv -f "$STAGED" "$EXPORT_FILE" || return 1
 STAGED=
 cmp -s "$SOURCE" "$EXPORT_FILE" || return 1
 echo "export=$EXPORT_FILE"
 echo "已移动到内部存储：$EXPORT_FILE"
 echo '完整配置副本已就绪，可用于导入应用隐藏配置。'
}
read_marker() {
 [ -f "$STATE/app-hide.pending" ] && canonical_file "$STATE/app-hide.pending" || return 0
 saved_boot=$(sed -n 's/^boot_id=//p' "$STATE/app-hide.pending")
 current_boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
 if [ -z "$saved_boot" ] || [ -z "$current_boot" ] || [ "$saved_boot" = "$current_boot" ]; then
  echo 'reboot_required=1'
 else
  echo 'reboot_required=0'
  echo 'live_reload=unverified'
 fi
 sed -n '/^backup=/p' "$STATE/app-hide.pending"
}
case "$1" in
 status)
  if detect_config; then ready=1; else ready=0; fi
  echo "app_hide_module_active=$MODULE_OK"
  echo "app_hide_module_compatible=$VERSION_OK"
  echo "app_hide_source_config_version=$SOURCE_CONFIG_VERSION"
  echo "app_hide_supported_config_version=$SUPPORTED_CONFIG_VERSION"
  echo "app_hide_candidates=$COUNT"
  echo "app_hide_unsafe_candidates=$UNSAFE"
  echo "app_hide_restore_ready=$ready"
  [ "$ready" != 1 ] || echo "app_hide_config=$TARGET"
  export_base=$(readlink -f "$EXPORT_ROOT" 2>/dev/null)
  if [ -n "$export_base" ] && [ -f "$export_base/app-hide-config.json" ] && [ ! -L "$export_base/app-hide-config.json" ]; then
   echo "app_hide_export_file=$export_base/app-hide-config.json"
  else
   echo 'app_hide_export_file='
  fi
  echo 'reload_method=reboot'
  read_marker
  ;;
 export)
  validate_source
  prepare_state
  export_json || fail '导出失败，未修改应用隐藏配置'
  ;;
 restore)
  [ "$2" = CONFIRM ] || fail '需要确认：将覆盖完整应用隐藏配置并备份原文件，写入后须重启'
  [ "$(id -u)" = 0 ] || fail '恢复应用隐藏配置需要 Root 权限'
  validate_source
  prepare_state
  if ! detect_config; then
   echo "未恢复：应用隐藏模块启用=$MODULE_OK，版本匹配=$VERSION_OK，候选目录=$COUNT，异常目录=$UNSAFE。不能猜测正在使用的配置目录。" >&2
   export_json || echo '备用导出失败；内置配置仍位于模块 config/app-hide.json' >&2
   exit 2
  fi
  BACKUP_ROOT="$STATE/app-hide-backups"
  if [ ! -e "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ]; then mkdir "$BACKUP_ROOT" || fail '创建备份目录失败'; fi
  canonical_dir "$BACKUP_ROOT" || fail '备份目录不安全'
  BACKUP="$BACKUP_ROOT/$(date +%Y%m%d-%H%M%S).$$"
  mkdir "$BACKUP" || fail '创建本次备份失败'
  before_stat=$(stat -c '%u %g %a %i %d %s %Y' "$TARGET") || fail '读取原配置元数据失败'
  before_context=$(ls -Zd "$TARGET" 2>/dev/null | awk '{print $1}')
  cp -p "$TARGET" "$BACKUP/config.json" && cmp -s "$TARGET" "$BACKUP/config.json" || fail '完整备份校验失败，未恢复'
  {
   printf 'target=%s\nstat_uid_gid_mode_inode_device_size_mtime=%s\nselinux=%s\nsha256=%s\n' "$TARGET" "$before_stat" "$before_context" "$(hash_file "$BACKUP/config.json")"
  } > "$BACKUP/metadata.txt" || fail '备份元数据保存失败，未恢复'
  STAGED="$TARGET_DIR/.app-hide.$$.tmp"
  (set -C; : > "$STAGED") 2>/dev/null || { STAGED=; fail '临时配置文件已存在，未覆盖'; }
  cat "$SOURCE" > "$STAGED" && cmp -s "$SOURCE" "$STAGED" || fail '新配置完整性校验失败'
  chown 1000:1000 "$STAGED" && chmod 600 "$STAGED" || fail '新配置属主或权限设置失败'
  case "$before_context" in
   *:*:*:*) chcon "$before_context" "$STAGED" || fail '新配置 SELinux 标签设置失败';;
  esac
  # Do not replace a config that was changed while its backup was being made.
  canonical_file "$TARGET" && [ "$(stat -c '%u %g %a %i %d %s %Y' "$TARGET")" = "$before_stat" ] &&
   cmp -s "$TARGET" "$BACKUP/config.json" || fail '应用隐藏原配置发生变化，请稍后重试'
  ROLLBACK_TMP="$TARGET_DIR/.app-hide-rollback.$$.tmp"
  (set -C; : > "$ROLLBACK_TMP") 2>/dev/null || { ROLLBACK_TMP=; fail '回滚临时文件已存在'; }
  cp -p "$BACKUP/config.json" "$ROLLBACK_TMP" && cmp -s "$BACKUP/config.json" "$ROLLBACK_TMP" || fail '准备原子回滚文件失败'
  case "$before_context" in
   *:*:*:*) chcon "$before_context" "$ROLLBACK_TMP" || fail '回滚文件 SELinux 标签设置失败';;
  esac
  MARKER_TMP="$STATE/.app-hide.pending.$$.tmp"
  (set -C; : > "$MARKER_TMP") 2>/dev/null || { MARKER_TMP=; fail '状态临时文件已存在'; }
  printf 'boot_id=%s\ntarget=%s\nbackup=%s\nsha256=%s\n' "$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" "$TARGET" "$BACKUP" "$SOURCE_SHA" > "$MARKER_TMP" || fail '准备状态记录失败'
  if [ -e "$STATE/app-hide.pending" ] || [ -L "$STATE/app-hide.pending" ]; then canonical_file "$STATE/app-hide.pending" || fail '状态记录路径不安全'; fi
  mv -f "$STAGED" "$TARGET" || fail '原子替换配置失败，原配置备份仍保留'
  STAGED=
  if ! canonical_file "$TARGET" || ! cmp -s "$SOURCE" "$TARGET" || [ "$(stat -c '%u:%g:%a' "$TARGET")" != 1000:1000:600 ]; then
   if mv -f "$ROLLBACK_TMP" "$TARGET" && cmp -s "$BACKUP/config.json" "$TARGET" &&
      [ "$(stat -c '%u %g %a %s %Y' "$TARGET")" = "$(stat -c '%u %g %a %s %Y' "$BACKUP/config.json")" ]; then
    ROLLBACK_TMP=
    echo '写入后校验失败，已原子恢复原配置并回读校验。' >&2
   else
    echo "写入后校验失败，自动回滚也未通过；原配置备份位于 $BACKUP/config.json。请勿继续使用未校验的配置。" >&2
   fi
   exit 1
  fi
  rm -f "$ROLLBACK_TMP" || fail '配置已写入，但删除回滚临时文件失败；仍须重启'
  ROLLBACK_TMP=
  mv -f "$MARKER_TMP" "$STATE/app-hide.pending" || fail '配置已写入，但状态记录失败；仍须重启。原配置备份已保留'
  MARKER_TMP=
  echo 'app_hide_restore=written'
  echo 'reboot_required=1'
  echo "backup=$BACKUP"
  echo '完整配置已写入并回读校验；请立即重启后使用。未调用未验证的实时重载接口，尚未确认运行中的应用隐藏后端已加载配置。'
  ;;
 *) fail '未知应用隐藏操作';;
esac
