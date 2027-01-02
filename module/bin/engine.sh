#!/system/bin/sh
# WebUI / 辅助脚本的 root 动作分发器。
MODDIR=${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
STATE=${STATE:-/data/adb/device_shield}
export MODDIR STATE
PATH=/data/adb/ksu/bin:/data/adb/magisk:/data/adb/ap/bin:/system/bin:/system/xbin:/vendor/bin:$PATH
export PATH
umask 077
mkdir -p "$STATE/tmp" || { echo '错误：无法创建状态目录' >&2; exit 1; }

fail() { echo "错误：$*" >&2; exit 1; }
need_confirm() { [ "${1:-}" = CONFIRM ] || fail '需要确认后才能执行'; }

valid_pkg() {
    case "$1" in
        ''|.*|*.|*..*|*[!A-Za-z0-9._]*) return 1;;
    esac
    case "$1" in *.*) return 0;; esac
    return 1
}
valid_model() {
    case "$1" in
        ''|*[!a-z0-9_-]*) return 1;;
    esac
    [ "${#1}" -le 64 ]
}
installed_pkg() {
    pm list packages 2>/dev/null | grep -Fxq "package:$1"
}
core_module_dir() { printf '%s' "$MODDIR"; }
current_boot() { cat /proc/sys/kernel/random/boot_id 2>/dev/null; }

ZBIN=/data/adb/modules/zygisksu/bin/zygiskd
read_zygisk() {
    [ -x "$ZBIN" ] || fail 'Zygisk Next 未安装'
    st=$("$ZBIN" status 2>/dev/null)
    ZD=$(printf '%s\n' "$st" | sed -n 's/^[[:space:]]*enforce_denylist:[[:space:]]*\([012]\).*/\1/p' | head -n 1)
    ZM=$(printf '%s\n' "$st" | sed -n 's/^[[:space:]]*memory_type:[[:space:]]*\([01]\).*/\1/p' | head -n 1)
    ZL=$(printf '%s\n' "$st" | sed -n 's/^[[:space:]]*linker:[[:space:]]*\([01]\).*/\1/p' | head -n 1)
    [ -n "$ZM" ] || ZM=$(cat /data/adb/zygisksu/memory_type 2>/dev/null)
    [ -n "$ZL" ] || ZL=$(cat /data/adb/zygisksu/linker 2>/dev/null)
    ZM=${ZM:-0}
    ZL=${ZL:-1}
    case "$ZD:$ZM:$ZL" in [012]:[01]:[01]) :;; *) fail '无法识别 Zygisk Next 当前配置，未执行修改';;
    esac
}
zygisk_status() {
    if [ ! -x "$ZBIN" ]; then
        echo 'zn_state=missing'
        echo 'zn_enforce='
        echo 'zn_memory='
        echo 'zn_linker='
        return 0
    fi
    if [ -f /data/adb/modules/zygisksu/disable ] || [ -f /data/adb/modules/zygisksu/remove ]; then
        echo 'zn_state=disabled'
        echo 'zn_enforce='
        echo 'zn_memory='
        echo 'zn_linker='
        return 0
    fi
    if read_zygisk 2>/dev/null; then
        echo 'zn_state=ready'
        echo "zn_enforce=$ZD"
        echo "zn_memory=$ZM"
        echo "zn_linker=$ZL"
    else
        echo 'zn_state=unknown'
        echo 'zn_enforce='
        echo 'zn_memory='
        echo 'zn_linker='
    fi
}
zygisk_set() {
    case "$1" in 0) zd=disabled;; 1) zd=enabled;; 2) zd=just_umount;; *) return 1;; esac
    case "$2" in 0) zm=default;; 1) zm=anonymous;; *) return 1;; esac
    case "$3" in 0) zl=system;; 1) zl=builtin;; *) return 1;; esac
    "$ZBIN" enforce-denylist "$zd" || return 1
    "$ZBIN" memory-type "$zm" || return 1
    "$ZBIN" linker "$zl" || return 1
    read_zygisk || return 1
    [ "$ZD:$ZM:$ZL" = "$1:$2:$3" ]
}

app_models_file() { printf '%s' "$MODDIR/config/app-models.tsv"; }
app_model_count() {
    f=$(app_models_file)
    [ -f "$f" ] || { echo 0; return; }
    grep -vE '^[[:space:]]*(#|$)' "$f" | wc -l | tr -d ' '
}

reboot_state() {
    boot=$(current_boot)
    applied=$(cat "$STATE/model.applied_boot" 2>/dev/null)
    if [ -n "$boot" ] && [ "$boot" = "$applied" ]; then echo active; else echo pending; fi
}

case "${1:-}" in
    status)
        echo 'core=1'
        echo 'core_version=1.0.0'
        echo "core_module=$([ -f "$MODDIR/module.prop" ] && echo 1 || echo 0)"
        echo "core_state=$([ -x "$MODDIR/bin/protect.sh" ] && [ -x "$ZBIN" ] && echo ready || echo partial)"
        echo "device_brand=$(getprop ro.product.brand)"
        echo "device_manufacturer=$(getprop ro.product.manufacturer)"
        echo "device_model=$(getprop ro.product.model)"
        echo "device_market=$(getprop ro.product.marketname)"
        echo "device_name=$(getprop ro.product.name)"
        echo "device_soc=$(getprop ro.soc.model)"
        echo "device_fingerprint=$(getprop ro.build.fingerprint)"
        echo "android=$(getprop ro.build.version.release)"
        echo "sdk=$(getprop ro.build.version.sdk)"
        echo 'root=1'
        if [ -e /data/adb/ksu/bin/ksud ]; then echo 'manager=KernelSU'; elif [ -e /data/adb/ap/bin/apd ]; then echo 'manager=APatch'; else echo 'manager=Root shell'; fi
        zygisk_status
        echo "zn_undo=$([ -f "$STATE/zygisk.before" ] && echo 1 || echo 0)"
        beat=$(cat "$STATE/protect.heartbeat" 2>/dev/null)
        now=$(date +%s)
        case "$beat" in ''|*[!0-9]*) echo 'protect_daemon=0';; *) [ $((now - beat)) -lt 25 ] && echo 'protect_daemon=1' || echo 'protect_daemon=0';; esac
        echo "protect_drm=$(sed -n 's/^drm=//p' "$STATE/protect.conf" 2>/dev/null | head -n 1)"
        echo "protect_device=$(sed -n 's/^device=//p' "$STATE/protect.conf" 2>/dev/null | head -n 1)"
        echo "protect_kill=$(sed -n 's/^kill=//p' "$STATE/protect.conf" 2>/dev/null | head -n 1)"
        echo "protect_scheme=$(sed -n 's/^scheme=//p' "$STATE/protect.conf" 2>/dev/null | head -n 1)"
        echo "shamiko=$([ -f "$STATE/shamiko.enabled" ] && echo 1 || echo 0)"
        if [ -z "$(getprop persist.logd.size 2>/dev/null)" ] && [ -z "$(getprop persist.logd.size.crash 2>/dev/null)" ] && [ -z "$(getprop persist.logd.size.system 2>/dev/null)" ] && [ -z "$(getprop persist.logd.size.main 2>/dev/null)" ]; then
            echo 'found_fixed=1'
        else
            echo 'found_fixed=0'
        fi
        echo "app_model_count=$(app_model_count)"
        gid=$(cat "$STATE/model.selected" 2>/dev/null)
        echo "global_model=$gid"
        if [ -n "$gid" ]; then echo "global_state=$(reboot_state)"; else echo 'global_state=none'; fi
        echo "mt_canary=$([ -d /data/user/0/bin.mt.plus.canary/shared_prefs ] && echo 1 || echo 0)"
        echo "mt_normal=$([ -d /data/user/0/bin.mt.plus/shared_prefs ] && echo 1 || echo 0)"
        ;;
    zygisk-status) zygisk_status;;
    zygisk-apply)
        need_confirm "$2"
        [ -x "$ZBIN" ] && [ ! -f /data/adb/modules/zygisksu/disable ] && [ ! -f /data/adb/modules/zygisksu/remove ] || fail 'Zygisk Next 未安装、未启用或待移除'
        read_zygisk || fail '无法读取 Zygisk Next 当前设置'
        before="$ZD $ZM $ZL"
        [ -f "$STATE/zygisk.before" ] || echo "$before" > "$STATE/zygisk.before"
        if ! zygisk_set 2 1 1; then
            zygisk_set $before || true
            fail '配置未全部通过，已尝试回滚；请在 Zygisk Next 管理器检查'
        fi
        echo "排除策略=仅还原挂载；匿名内存=开启；内置链接器=开启。回读通过（$ZD/$ZM/$ZL）。"
        echo '建议重启，让已运行进程也应用新策略。'
        ;;
    zygisk-undo)
        need_confirm "$2"
        [ -x "$ZBIN" ] || fail 'Zygisk Next 未安装'
        [ -f "$STATE/zygisk.before" ] || fail '暂无 Zygisk 配置备份'
        read_zygisk || fail '无法读取当前设置'
        before="$ZD $ZM $ZL"
        desired=$(cat "$STATE/zygisk.before")
        if ! zygisk_set $desired; then
            zygisk_set $before || true
            fail '撤销未完成，已尝试回滚'
        fi
        rm -f "$STATE/zygisk.before"
        echo "已恢复首次配置前的 Zygisk Next 设置（$ZD/$ZM/$ZL）。建议重启。"
        ;;
    app-model-list)
        f=$(app_models_file)
        [ -f "$f" ] || exit 0
        grep -vE '^[[:space:]]*(#|$)' "$f" || true
        ;;
    app-model-set)
        pkg=$2; mid=$3; need_confirm "$4"
        valid_pkg "$pkg" || fail '应用包名格式无效'
        valid_model "$mid" || fail '机型方案标识无效'
        installed_pkg "$pkg" || fail '目标应用未安装'
        [ -s "$MODDIR/models/$mid.prop" ] || fail '机型方案不存在'
        f=$(app_models_file)
        [ -f "$f" ] || printf '# package<TAB>model-id\n' > "$f"
        tmp="$STATE/tmp/app-models.new"
        awk -v p="$pkg" -v m="$mid" 'BEGIN{FS=OFS="\t"} /^#/ {print;next} $1==p {next} NF>=2 {print} END{print p,m}' "$f" > "$tmp" || fail '生成配置失败'
        cat "$tmp" > "$f" || fail '写入配置失败'
        chmod 600 "$f" 2>/dev/null
        n=$(grep -c "^$pkg	$mid$" "$f" 2>/dev/null)
        [ "$n" = 1 ] || fail '配置回读不一致'
        echo "已为 $pkg 指定机型方案：$mid"
        echo '请完全退出并重新打开目标应用；若未生效，请重启设备。'
        ;;
    app-model-remove)
        pkg=$2; need_confirm "$3"
        valid_pkg "$pkg" || fail '应用包名格式无效'
        f=$(app_models_file)
        [ -f "$f" ] || fail '当前没有单独应用机型配置'
        tmp="$STATE/tmp/app-models.new"
        awk -v p="$pkg" 'BEGIN{FS=OFS="\t"} /^#/ {print;next} $1==p {next} {print}' "$f" > "$tmp" || fail '生成配置失败'
        cat "$tmp" > "$f" || fail '写入配置失败'
        chmod 600 "$f" 2>/dev/null
        if grep -q "^$pkg	" "$f" 2>/dev/null; then fail '回读发现旧配置仍然存在'; fi
        echo "已移除 $pkg 的单独机型方案。重新打开目标应用后恢复原生显示。"
        ;;
    global-model-status)
        gid=$(cat "$STATE/model.selected" 2>/dev/null)
        echo "global_model=$gid"
        if [ -n "$gid" ]; then echo "global_state=$(reboot_state)"; else echo 'global_state=none'; fi
        echo "current_brand=$(getprop ro.product.brand)"
        echo "current_model=$(getprop ro.product.model)"
        echo "current_market=$(getprop ro.product.marketname)"
        ;;
    global-model-apply)
        mid=$2; need_confirm "$3"
        valid_model "$mid" || fail '机型方案标识无效'
        src="$MODDIR/models/$mid.prop"
        [ -s "$src" ] || fail '机型方案不存在'
        grep -q '^ro\.product\.model=' "$src" || fail '方案缺少机型字段'
        conflict=""
        for d in /data/adb/modules/*; do
            [ -d "$d" ] || continue
            name=${d##*/}
            [ "$name" = "device_spoof" ] && continue
            [ -f "$d/disable" ] || [ -f "$d/remove" ] && continue
            if [ -f "$d/system.prop" ] && grep -qE '^ro\.product\.(model|brand|manufacturer)=' "$d/system.prop" 2>/dev/null; then
                conflict="${conflict}${conflict:+, }$name"
            fi
        done
        [ -z "$conflict" ] || fail "检测到其他改机型模块：$conflict。请先停用它们并重启后再应用全局方案"
        cp "$src" "$STATE/global.prop.new" || fail '准备全局方案失败'
        if [ -f "$STATE/global.prop" ]; then cp "$STATE/global.prop" "$STATE/global.prop.before"; fi
        mv "$STATE/global.prop.new" "$STATE/global.prop" || fail '写入全局方案失败'
        printf '%s\n' "$mid" > "$STATE/model.selected"
        rm -f "$STATE/model.applied_boot"
        chmod 600 "$STATE/global.prop" "$STATE/model.selected" 2>/dev/null
        name=$(awk -F= '$1=="ro.product.marketname"{print $2;exit}' "$src")
        [ -n "$name" ] || name=$mid
        echo "全局机型已设置为：$name（$mid）"
        echo '属性将在下次开机时统一加载；重启后生效。可随时停用并重启恢复原生。'
        ;;
    global-model-undo)
        need_confirm "$2"
        [ -f "$STATE/model.selected" ] || fail '当前没有全局机型设置'
        rm -f "$STATE/global.prop" "$STATE/model.selected" "$STATE/model.applied_boot"
        echo '已停用全局机型；重启后恢复系统原生属性，单独应用方案不受影响。'
        ;;
    found-fix)
        shift
        exec sh "$MODDIR/bin/found-fix.sh" "$@"
        ;;
    app-hide-status|app-hide-export|app-hide-restore)
        sub=${1#app-hide-}
        shift
        exec sh "$MODDIR/bin/app-hide.sh" "$sub" "$@"
        ;;
    mt-status|mt-apply|mt-undo)
        exec sh "$MODDIR/bin/mt.sh" "$@"
        ;;
    protect-status|protect-set|protect-logs)
        exec sh "$MODDIR/bin/features.sh" "$@"
        ;;
    shamiko-apply)
        exec sh "$MODDIR/bin/addons.sh" shamiko-apply "$2"
        ;;
    addon-status)
        exec sh "$MODDIR/bin/addons.sh" addon-status
        ;;
    clean-scan)
        shift
        exec sh "$MODDIR/bin/cleangame.sh" scan "$@"
        ;;
    clean-game)
        shift
        exec sh "$MODDIR/bin/cleangame.sh" clean "$@"
        ;;
    logs)
        echo '── 星盾日志 ──'
        tail -n 90 "$STATE/protect.log" 2>/dev/null || true
        echo '── 环境基线 ──'
        tail -n 40 "$STATE/addons.log" 2>/dev/null || true
        echo '── 星盾结果 ──'
        for f in drm.result device.result kill.result shamiko.result; do
            [ -f "$STATE/$f" ] && echo "$f: $(cat "$STATE/$f")"
        done
        ;;
    reboot)
        need_confirm "$2"
        echo '正在重启设备…'
        sync
        svc power reboot >/dev/null 2>&1 || reboot
        ;;
    *)
        fail '未知命令'
        ;;
esac
