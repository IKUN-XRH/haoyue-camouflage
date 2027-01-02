#!/system/bin/sh
# 皓月 · arm64 安装脚本

if ! command -v ui_print >/dev/null 2>&1; then ui_print() { echo "$1"; }; fi
if ! command -v abort >/dev/null 2>&1; then abort() { echo "$1"; exit 1; }; fi
if ! command -v set_perm >/dev/null 2>&1; then set_perm() { chown "$2:$3" "$1" 2>/dev/null; chmod "$4" "$1" 2>/dev/null; }; fi
if ! command -v set_perm_recursive >/dev/null 2>&1; then
    set_perm_recursive() {
        chown -R "$2:$3" "$1" 2>/dev/null
        find "$1" -type d -exec chmod "$4" {} + 2>/dev/null
        find "$1" -type f -exec chmod "$5" {} + 2>/dev/null
    }
fi

LOCALE_VALUE=""
for _p in persist.sys.locale ro.product.locale persist.sys.language ro.product.locale.language; do
    _v=$(getprop "$_p" 2>/dev/null)
    [ -n "$_v" ] && LOCALE_VALUE="$_v" && break
done
case "$LOCALE_VALUE" in zh*) LANG_CN=true ;; *) LANG_CN=false ;; esac
tr_print() { if $LANG_CN; then ui_print "$1"; else ui_print "$2"; fi; }

moddir="${MODPATH:-}"
[ -n "$moddir" ] || moddir="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)"

# 1. 平台校验
abi="$(getprop ro.product.cpu.abi 2>/dev/null)"
case "$abi" in arm64*) : ;; *) abort "! 仅支持 arm64（当前 ro.product.cpu.abi=$abi）" ;; esac
sdk="$(getprop ro.build.version.sdk 2>/dev/null)"
[ -n "$sdk" ] && [ "$sdk" -ge 29 ] 2>/dev/null || abort "! 需要 Android 10 / SDK 29 或更高"
tr_print "- 平台：$abi / SDK $sdk" "- Platform: $abi / SDK $sdk"

# 2. 外部 Zygisk 宿主检查（Zygisk Next 必须单独安装，不内嵌）
if find /data/adb/modules /data/adb/modules_update /data/adb/ksu/lib -name "libzygisk.so" -o -name "libzygisk64.so" 2>/dev/null | grep -q .; then
    :
else
    abort "! 未检测到 Zygisk 实现；请先安装 Zygisk Next（含 Zygisk Next 的模块不打包进本模块）"
fi

# 3. 原皓月配置（保持原逻辑）
CONFIG_DIR=/data/adb/device_spoof/config
CONFIG_FILE=$CONFIG_DIR/config.toml
chooseport() {
    local timeout=10 count=0 key_event
    while [ $count -lt $timeout ]; do
        key_event=$(timeout 1 getevent -lc 1 2>&1 | grep VOLUME | grep " DOWN")
        if [ -n "$key_event" ]; then
            echo "$key_event" | grep VOLUMEUP >/dev/null && return 0 || return 1
        fi
        count=$((count + 1))
    done
    return 1
}
mkdir -p "$CONFIG_DIR" || abort "! 无法创建 $CONFIG_DIR"
chmod 755 "$CONFIG_DIR"
SHOULD_COPY_CONFIG=true
if [ -f "$CONFIG_FILE" ]; then
    tr_print "- 检测到已有皓月配置，10 秒内按音量+使用默认配置，否则保留现有配置" "- Existing Haoyue config detected; Vol+ = use default, otherwise keep"
    if chooseport; then
        BACKUP_FILE="$CONFIG_DIR/$(date +%Y%m%d_%H%M%S)_config.toml.bak"
        cp -f "$CONFIG_FILE" "$BACKUP_FILE" 2>/dev/null
        chmod 644 "$BACKUP_FILE" 2>/dev/null
    else
        SHOULD_COPY_CONFIG=false
    fi
fi
if [ "$SHOULD_COPY_CONFIG" = true ] && [ -f "$moddir/config.toml" ]; then
    cp -f "$moddir/config.toml" "$CONFIG_FILE" || abort "! 无法写入 $CONFIG_FILE"
    chmod 644 "$CONFIG_FILE"
fi

# 4. KeyMint 状态与种子
mkdir -p /data/adb/key || abort "! 无法创建 /data/adb/key"
chmod 700 /data/adb/key
mkdir -p /data/misc/keystore/key/logs || abort "! 无法创建 KeyMint keystore 目录"
chown 1017:1017 /data/misc/keystore/key /data/misc/keystore/key/logs 2>/dev/null
chmod 770 /data/misc/keystore/key /data/misc/keystore/key/logs 2>/dev/null
if [ ! -e /data/adb/key/keydata ] && [ ! -L /data/adb/key/keydata ]; then ln -s /data/misc/keystore/key /data/adb/key/keydata; fi
rm -f /data/adb/key/restart.keymint /data/adb/key/restart.injector /data/adb/key/restart.all
mkdir -p /data/misc/keystore/key/data
chown 1017:1017 /data/misc/keystore/key/data 2>/dev/null
chmod 770 /data/misc/keystore/key/data 2>/dev/null
if [ ! -f /data/misc/keystore/key/data/google_attestation_status.json ] && [ -f "$moddir/submodules/keymint/google_attestation_status.json" ]; then
    cp -f "$moddir/submodules/keymint/google_attestation_status.json" /data/misc/keystore/key/data/google_attestation_status.json 2>/dev/null
    chown 1017:1017 /data/misc/keystore/key/data/google_attestation_status.json 2>/dev/null
    chmod 600 /data/misc/keystore/key/data/google_attestation_status.json 2>/dev/null
fi
for pair in \
    "keybox.xml:/data/misc/keystore/key/keybox.xml" \
    "keybox.xml:/data/misc/keystore/key/keybox_strongbox.xml" \
    "injector.toml:/data/misc/keystore/key/injector.toml"; do
    src_name=${pair%%:*}
    dst_path=${pair#*:}
    if [ ! -f "$dst_path" ] && [ -f "$moddir/submodules/keymint/$src_name" ]; then
        cp -f "$moddir/submodules/keymint/$src_name" "$dst_path" || abort "! 无法初始化 $dst_path"
    fi
    [ -f "$dst_path" ] && { chown 1017:1017 "$dst_path" 2>/dev/null; chmod 600 "$dst_path" 2>/dev/null; }
done

# 5. 星盾 / 机型 / 清理状态初始化
STATE=/data/adb/device_shield
mkdir -p "$STATE" || abort "! 无法创建 $STATE"
chmod 700 "$STATE"
umask 077
if [ ! -f "$STATE/protect.conf" ] && [ -f "$moddir/config/protect.conf" ]; then
    cp -f "$moddir/config/protect.conf" "$STATE/protect.conf" || abort "! 无法初始化星盾配置"
    fmt=$(cat /vendor/etc/vintf/manifest.xml /vendor/etc/vintf/manifest/*.xml 2>/dev/null | awk '/<hal format=/ {f=($0 ~ /aidl/) ? "A" : "B"} /IDrmFactory\/widevine/ {print f; exit}')
    if [ "$fmt" = B ] || { [ -z "$fmt" ] && [ -f /vendor/lib64/libwvhidl.so ] && [ ! -f /vendor/lib64/libwvaidl.so ]; }; then
        sed -i 's/^scheme=.*/scheme=B/' "$STATE/protect.conf" 2>/dev/null
    fi
fi
if [ ! -s "$STATE/drmid" ]; then
    od -An -N32 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n' > "$STATE/drmid" || abort "! 无法生成 DRM ID"
fi
grep -qE '^[0-9a-f]{64}$' "$STATE/drmid" || abort "! 星盾 DRM ID 格式错误"
: > "$STATE/shamiko.enabled"
chmod 600 "$STATE/drmid" "$STATE/protect.conf" "$STATE/shamiko.enabled" 2>/dev/null
if [ ! -f "$moddir/config/app-models.tsv" ]; then
    printf '# package<TAB>model-id\n' > "$moddir/config/app-models.tsv" 2>/dev/null
fi
chmod 600 "$moddir/config/app-models.tsv" 2>/dev/null
rm -f "$STATE/apk-install.pending"

# 6. 应用隐藏后端配置种子：不安装管理器，直接写 config.json（首次无配置时）
hfirst=""
for d in /data/misc/hide_my_applist*; do [ -d "$d" ] && { hfirst="$d"; break; }; done
if [ -z "$hfirst" ]; then
    suffix=$(tr -dc 'a-z0-9' < /dev/urandom 2>/dev/null | dd bs=1 count=16 2>/dev/null)
    [ -n "$suffix" ] || suffix=$(date +%s)
    hfirst="/data/misc/hide_my_applist_$suffix"
    mkdir -p "$hfirst" || hfirst=""
fi
if [ -n "$hfirst" ]; then
    if [ ! -f "$hfirst/config.json" ] && [ -f "$moddir/config/app-hide.json" ]; then
        cp -f "$moddir/config/app-hide.json" "$hfirst/config.json" 2>/dev/null
    fi
    chown 1000:1000 "$hfirst" 2>/dev/null
    chmod 700 "$hfirst" 2>/dev/null
    [ -f "$hfirst/config.json" ] && { chown 1000:1000 "$hfirst/config.json" 2>/dev/null; chmod 600 "$hfirst/config.json" 2>/dev/null; }
fi

# 7. 权限
set_perm_recursive "$MODPATH" 0 0 0755 0644
for f in post-fs-data.sh service.sh uninstall.sh customize.sh; do [ -f "$MODPATH/$f" ] && set_perm "$MODPATH/$f" 0 0 0755; done
set_perm_recursive "$MODPATH/bin" 0 0 0755 0755
set_perm_recursive "$MODPATH/libs" 0 0 0755 0755
set_perm_recursive "$MODPATH/payloads" 0 0 0755 0755
set_perm_recursive "$MODPATH/lib/drm" 0 0 0755 0755
[ -f "$MODPATH/zygisk/arm64-v8a.so" ] && set_perm "$MODPATH/zygisk/arm64-v8a.so" 0 0 0755
for f in libgadget.so libhwmock.so; do [ -f "$MODPATH/lib/$f" ] && set_perm "$MODPATH/lib/$f" 0 0 0755; done
[ -f "$MODPATH/classes.dex" ] && set_perm "$MODPATH/classes.dex" 0 0 0644
[ -f "$MODPATH/entrypoint" ] && set_perm "$MODPATH/entrypoint" 0 0 0644
if [ -d "$MODPATH/submodules/keymint" ]; then
    set_perm_recursive "$MODPATH/submodules/keymint" 0 0 0755 0644
    for f in daemon daemon-injector post-fs-data.sh service.sh; do [ -f "$MODPATH/submodules/keymint/$f" ] && set_perm "$MODPATH/submodules/keymint/$f" 0 0 0755; done
fi
[ -f "$MODPATH/config.toml" ] && rm -f "$MODPATH/config.toml"

# 8. 旧版同名模块提示：按显示名检测，避免与新 id 并存导致重复 Zygisk 入口
for pm in /data/adb/modules/*/module.prop /data/adb/modules_update/*/module.prop; do
    [ -f "$pm" ] || continue
    olddir=${pm%/module.prop}
    [ "$olddir" = "$MODPATH" ] && continue
    [ "$olddir" = /data/adb/modules/device_spoof ] && continue
    [ "$olddir" = /data/adb/modules_update/device_spoof ] && continue
    if grep -qx 'name=皓月' "$pm" 2>/dev/null; then
        tr_print "! 检测到另一份皓月模块（$olddir）：请先卸载旧模块并重启，避免重复 Zygisk 入口" "! Another Haoyue module found at $olddir: uninstall the old module before reboot to avoid duplicate Zygisk entries"
    fi
done

tr_print "- 安装完成：请重启后在 KernelSU 管理器 → 模块 → 皓月 → WebUI 配置" "- Installation complete: reboot then open KernelSU WebUI for 皓月"
tr_print "- 依赖：KernelSU + 外部 Zygisk Next；请先移除旧的独立模块" "- Requires KernelSU + external Zygisk Next; remove old standalone modules first"
