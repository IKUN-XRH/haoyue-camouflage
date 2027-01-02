#!/system/bin/sh
# 游戏缓存 / 本地临时目录清理。
#
# Two rule sets:
#   safe : caches, code caches, logs and known temporary game folders.
#          Keeps shared_prefs, databases and account/login files.
#   deep : safe + local login state, settings databases, game marker/token
#          files and embedded WebView state. The user must confirm that a
#          re-login or resource re-download may be required.
#
# This script only removes paths below the selected package's own data or
# external Android/data directory. It never changes device identifiers, never
# flushes iptables, and never touches Download/Documents or OBB directories.
set -u

STATE=${STATE:-/data/adb/device_shield}
ROOT=${XX_TEST_ROOT:-}
ACTION=${1:-}
PKG=${2:-}
MODE=${3:-}
CONFIRM=${4:-}

die() { echo "错误：$*" >&2; echo "RESULT|pkg=${PKG}|mode=${MODE:-}|removed=0|freed_kb=0|users=|status=error|reason=$*"; exit 1; }

valid_pkg() {
    case "$1" in
        ''|.*|*.|*..*|*[!A-Za-z0-9._]*) return 1;;
    esac
    case "$1" in
        *.*) return 0;;
        *) return 1;;
    esac
}

known_game() {
    case "$1" in
        com.tencent.tmgp.pubgmhd|com.tencent.tmgp.dfm|com.proxima.dfm|com.garena.game.df|\
        com.tencent.tmgp.codev|com.tencent.rmcn|com.tencent.mf.uam|com.proximabeta.mf.uamo|\
        com.tw.mf.uamo.kbinstaller) return 0;;
    esac
    return 1
}

delta_game() {
    case "$1" in
        com.tencent.tmgp.dfm|com.proxima.dfm|com.garena.game.df) return 0;;
    esac
    return 1
}

game_label() {
    case "$1" in
        com.tencent.tmgp.pubgmhd) echo '和平精英';;
        com.tencent.tmgp.dfm) echo '三角洲行动 · 国服';;
        com.proxima.dfm) echo '三角洲行动 · 国际服';;
        com.garena.game.df) echo '三角洲行动 · Garena服';;
        com.tencent.tmgp.codev) echo '无畏契约';;
        com.tencent.rmcn) echo '失控进化';;
        com.tencent.mf.uam) echo '暗区突围 · 国服';;
        com.proximabeta.mf.uamo) echo '暗区突围 · 国际服';;
        com.tw.mf.uamo.kbinstaller) echo '暗区突围 · 台服';;
        *) echo '通用游戏清理';;
    esac
}

case "$ACTION" in
    scan|clean) : ;;
    *) die '用法：cleangame.sh scan|clean <pkg> <safe|deep> [CONFIRM]';;
esac
valid_pkg "$PKG" || die '包名格式无效（仅允许字母、数字、点、下划线）'
case "$MODE" in
    safe|deep) : ;;
    *) die '模式只能是 safe 或 deep';;
esac
if [ "$MODE" = deep ] && ! known_game "$PKG"; then
    die '通用清理仅支持安全模式；深度模式只对内置游戏规则开放'
fi
if [ "$ACTION" = clean ] && [ "$CONFIRM" != CONFIRM ]; then
    die '需要确认后才能清理'
fi
if [ -n "$ROOT" ]; then
    case "$ROOT" in
        /*) : ;;
        *) die 'XX_TEST_ROOT 必须是绝对路径';;
    esac
    [ "$(id -u)" = 0 ] || die '需要 Root 权限'
else
    [ "$(id -u)" = 0 ] || die '需要 Root 权限'
fi

LABEL=$(game_label "$PKG")

# Discover every user profile that has data for this package.
UIDS=""
for pkgdir in "$ROOT"/data/user/*/"$PKG" "$ROOT"/data/user_de/*/"$PKG" "$ROOT"/data/media/*/Android/data/"$PKG"; do
    [ -d "$pkgdir" ] || continue
    rest=${pkgdir#"$ROOT"/}
    case "$rest" in
        data/user/*) uid=${rest#data/user/}; uid=${uid%%/*};;
        data/user_de/*) uid=${rest#data/user_de/}; uid=${uid%%/*};;
        data/media/*) uid=${rest#data/media/}; uid=${uid%%/*};;
        *) continue;;
    esac
    case "$uid" in ''|*[!0-9]*) continue;; esac
    case " $UIDS " in *" $uid "*) :;; *) UIDS="${UIDS:+$UIDS }$uid";; esac
done
UIDS=$(printf '%s\n' $UIDS | sort -nu | tr '\n' ' ' | sed 's/ $//')

if [ -z "$UIDS" ]; then
    echo "$LABEL · $PKG"
    echo "未发现本地数据目录（可能未安装或已清理）。"
    echo "RESULT|pkg=$PKG|mode=$MODE|removed=0|freed_kb=0|users=|status=empty"
    exit 0
fi

# Refuse to clean while the package is alive. Residual directories of an
# uninstalled package are allowed (am force-stop is simply a no-op there).
if [ -z "$ROOT" ]; then
    for uid in $UIDS; do
        am force-stop --user "$uid" "$PKG" >/dev/null 2>&1 || true
    done
    sleep 1
    if pidof "$PKG" >/dev/null 2>&1; then
        die '目标进程仍在运行，未能停止；已中止清理'
    fi
fi

REMOVED=0
FREED=0
FAILED=0
SCANNED=0

is_within() {
    case "$2" in
        "$1"/*) return 0;;
    esac
    return 1
}

# Remove (or pretend to remove during scan) one path below, and only below,
# the canonical package data root. Symlink leaves and symlinked ancestors are
# rejected by comparing canonical paths.
handle() {
    local path="$1" base="$2" realbase realpath kb
    [ -e "$path" ] || [ -L "$path" ] || return 0
    SCANNED=$((SCANNED + 1))
    realbase=$(readlink -f "$base" 2>/dev/null)
    [ -n "$realbase" ] || { FAILED=$((FAILED + 1)); echo "跳过：无法解析数据目录 $base" >&2; return 0; }
    if [ -L "$path" ]; then
        echo "跳过链接：${path#$ROOT}"
        return 0
    fi
    realpath=$(readlink -f "$path" 2>/dev/null)
    if [ -z "$realpath" ] || ! is_within "$realbase" "$realpath"; then
        FAILED=$((FAILED + 1))
        echo "拒绝越界/重定向路径：${path#$ROOT}" >&2
        return 0
    fi
    kb=$(du -sk "$realpath" 2>/dev/null | awk 'NR==1{print $1}')
    case "$kb" in ''|*[!0-9]*) kb=0;; esac
    if [ "$ACTION" = clean ]; then
        rm -rf -- "$realpath" 2>/dev/null || { FAILED=$((FAILED + 1)); echo "删除失败：${path#$ROOT}" >&2; return 0; }
        if [ -e "$realpath" ] || [ -L "$realpath" ]; then
            FAILED=$((FAILED + 1))
            echo "删除未完成：${path#$ROOT}" >&2
            return 0
        fi
        echo "已清理：${path#$ROOT}"
    else
        echo "可清理：${path#$ROOT}（约 $(( (kb + 1023) / 1024 )) MB）"
    fi
    REMOVED=$((REMOVED + 1))
    FREED=$((FREED + kb))
}

remove_set() {
    local base="$1"
    shift
    [ -d "$base" ] && [ ! -L "$base" ] || return 0
    for rel in "$@"; do
        handle "$base/$rel" "$base"
    done
}

SAFE_INTERNAL="cache code_cache app_crashrecord app_tbs app_tbs_64 app_textures \
app_texturespp_tbs_64 files/ano_tmp files/cache/ano_tmp files/.ano_cache files/ano_cache .ano_cache ano_cache \
files/tdm_tmp files/live_log files/wupSCache files/crash files/perfsight \
files/apm_qcc files/apm_qcc_finally files/apm_qcc_preonce files/apm_qcc_preonce_cache files/hawk_data"

DEEP_INTERNAL="shared_prefs databases app_databases app_webview app_x5webview app_crashSight \
app_midaslib_0 app_midaslib_1 app_midasodex app_midasplugins \
files/data files/app files/beacon files/popup files/qm files/tbs files/shell_cache \
files/tdm_counter files/tri_init files/live_log files/wupSCache"

SAFE_EXTERNAL="cache files/cache files/ano_tmp files/tdm_tmp files/live_log"
DEEP_EXTERNAL="files/logs files/log files/UE4Game/DeltaForce/DeltaForce/Saved/LoadTrack"

DELTA_FILES="files/login-identifier.txt files/jwt_token.txt files/itop_login.txt files/MSDK.mmap3 \
files/HANYCJLZOEUS_TOKEN2.dat files/tdm_track.dat files/TRI_CM_AUDIT files/ace_shell_di.dat \
files/com.tencent.qimei.sdk.QimeiSDK files/com.tencent.tdm.qimei.sdk.QimeiSDK files/com.tencent.tbs.qimei.sdk.QimeiSDK \
files/com.tencent.tmgp.dfm_core_godcmd_history files/UE4Game/DeltaForce/DeltaForce/Saved/LoadTrack"

echo "皓月清理 · $LABEL"
echo "目标：$PKG · $([ "$MODE" = deep ] && echo '深度清理' || echo '安全清理') · 用户：$UIDS"
echo "范围：仅限该应用自身的数据与 Android/data 目录。"

for uid in $UIDS; do
    base="$ROOT/data/user/$uid/$PKG"
    remove_set "$base" $SAFE_INTERNAL
    de="$ROOT/data/user_de/$uid/$PKG"
    remove_set "$de" cache code_cache
    ext="$ROOT/data/media/$uid/Android/data/$PKG"
    remove_set "$ext" $SAFE_EXTERNAL
    if [ "$MODE" = deep ]; then
        remove_set "$base" $DEEP_INTERNAL
        remove_set "$de" shared_prefs databases
        remove_set "$ext" $DEEP_EXTERNAL
        if delta_game "$PKG"; then
            remove_set "$base" $DELTA_FILES
            # Marker files are only matched inside the package's own ano_tmp
            # family. Parent directories may already be gone, which is fine.
            for ano in "files/ano_tmp/custom_cache" "files/ano_tmp" "files/cache/ano_tmp" "files/.ano_cache" "files/ano_cache"; do
                adir="$base/$ano"
                [ -d "$adir" ] && [ ! -L "$adir" ] || continue
                find "$adir" -maxdepth 2 -type f -name 'mrpcs*' 2>/dev/null | while IFS= read -r marker; do
                    handle "$marker" "$base"
                done
            done
        fi
    fi
done

MB=$(( (FREED + 1023) / 1024 ))
if [ "$FAILED" -gt 0 ]; then
    echo "完成，但有 $FAILED 项被安全拒绝或失败；成功处理 $REMOVED 项，约 ${MB} MB。"
    echo "RESULT|pkg=$PKG|mode=$MODE|removed=$REMOVED|freed_kb=$FREED|users=$(echo $UIDS | tr ' ' ',')|status=partial|failed=$FAILED"
    exit 2
fi
if [ "$REMOVED" = 0 ]; then
    echo "没有匹配到可清理的目录。"
    echo "RESULT|pkg=$PKG|mode=$MODE|removed=0|freed_kb=0|users=$(echo $UIDS | tr ' ' ',')|status=empty"
    exit 0
fi
if [ "$ACTION" = clean ]; then
    echo "完成：清理 $REMOVED 项，释放约 ${MB} MB。"
else
    echo "扫描：可清理 $REMOVED 项，约 ${MB} MB。"
fi
echo "RESULT|pkg=$PKG|mode=$MODE|removed=$REMOVED|freed_kb=$FREED|users=$(echo $UIDS | tr ' ' ',')|status=ok"
[ "$ACTION" = clean ] && [ "$MODE" = deep ] && echo "提示：深度清理后可能需要重新登录；本脚本不会触碰 OBB、Download 或 Documents。"
exit 0
