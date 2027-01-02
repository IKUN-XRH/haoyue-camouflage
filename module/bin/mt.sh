#!/system/bin/sh
# MT Manager 工作目录迁移。
# Preserves every other MT preference, backs up the XML, and moves the old
# work folder into /storage/emulated/0/XIAOXIN. A pre-existing XIAOXIN folder
# is only replaced when it contains nothing but MT's .recycle directory.
MODDIR=${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
STATE=${STATE:-/data/adb/device_shield}
SHARED=/storage/emulated/0
DEST="$SHARED/XIAOXIN"

fail() { echo "错误：$*" >&2; exit 1; }
valid_pkg() { case "$1" in bin.mt.plus|bin.mt.plus.canary) return 0;; esac; return 1; }

resolve_prefs() {
    MT_PKG=$1
    MT_DIR="/data/user/0/$MT_PKG"
    MT_FILE="$MT_DIR/shared_prefs/${MT_PKG}_preferences.xml"
    if [ ! -f "$MT_FILE" ]; then
        MT_FILE=""
        for f in "$MT_DIR"/shared_prefs/*.xml; do
            [ -f "$f" ] || continue
            if grep -qE 'name="(mt2_path|enable_recycle_bin)"' "$f"; then
                MT_FILE=$f
                break
            fi
        done
    fi
}

read_path() {
    sed -n 's/.*<string name="mt2_path">\([^<]*\)<\/string>.*/\1/p' "$1" | head -n 1
}

normalize_path() {
    p=$1
    case "$p" in
        /sdcard/*) p="$SHARED/${p#/sdcard/}";;
        /storage/emulated/0/*) :;;
        /storage/self/primary/*) p="$SHARED/${p#/storage/self/primary/}";;
        *) return 1;;
    esac
    printf '%s' "$p"
}

validate_leaf() {
    leaf=$1
    case "$leaf" in ''|*[!A-Za-z0-9_-]*) return 1;; esac
    return 0
}

shared_real() { readlink -f "$SHARED" 2>/dev/null; }

is_direct_child() {
    target=$1
    base=$2
    [ "$(dirname "$target")" = "$base" ] || return 1
    [ "$(readlink -f "$(dirname "$target")" 2>/dev/null)" = "$(readlink -f "$base" 2>/dev/null)" ] || return 1
    return 0
}

pick_pkg() {
    if [ -n "${1:-}" ]; then
        valid_pkg "$1" || fail '只支持 MT 正式版或 Canary 版'
        PKG=$1
    elif [ -d "/data/user/0/bin.mt.plus.canary" ]; then
        PKG=bin.mt.plus.canary
    elif [ -d "/data/user/0/bin.mt.plus" ]; then
        PKG=bin.mt.plus
    else
        fail '未检测到 MT 管理器'
    fi
}

mt_installed() {
    pm list packages 2>/dev/null | grep -Fxq "package:$1" || [ -d "/data/user/0/$1" ]
}

mt_status() {
    pick_pkg "${1:-}"
    resolve_prefs "$PKG"
    echo "mt_pkg=$PKG"
    echo "mt_installed=$(mt_installed "$PKG" && echo 1 || echo 0)"
    if [ -n "$MT_FILE" ] && [ -f "$MT_FILE" ] && [ ! -L "$MT_FILE" ]; then
        echo 'mt_prefs=1'
        old=$(read_path "$MT_FILE")
        old=$(normalize_path "$old" 2>/dev/null) || old=""
        old=${old:-$SHARED/MT2}
        echo "mt_path=$old"
        [ -d "$old" ] && echo 'mt_old_exists=1' || echo 'mt_old_exists=0'
        [ -f "$STATE/mt-undo-$PKG" ] && echo 'mt_undo=1' || echo 'mt_undo=0'
    else
        echo 'mt_prefs=0'
        echo 'mt_path='
        echo 'mt_old_exists=0'
        echo 'mt_undo=0'
    fi
    echo "mt_target=$DEST"
    if [ -d "$DEST" ] && [ ! -L "$DEST" ]; then
        echo 'mt_target_exists=1'
        if [ -z "$(find "$DEST" -mindepth 1 -maxdepth 1 ! -name .recycle -print -quit 2>/dev/null)" ]; then
            echo 'mt_target_mergeable=1'
        else
            echo 'mt_target_mergeable=0'
        fi
    else
        echo 'mt_target_exists=0'
        echo 'mt_target_mergeable=1'
    fi
}

mt_apply() {
    pick_pkg "$1"
    [ "${2:-}" = CONFIRM ] || fail '需要确认'
    resolve_prefs "$PKG"
    [ -n "$MT_FILE" ] && [ -f "$MT_FILE" ] && [ ! -L "$MT_FILE" ] || fail '未找到 MT 设置文件，请先打开 MT 管理器一次再重试'
    mt_installed "$PKG" || fail 'MT 管理器未安装'

    OLD=$(read_path "$MT_FILE")
    [ -n "$OLD" ] || OLD="$SHARED/MT2"
    OLD=$(normalize_path "$OLD" 2>/dev/null) || fail '当前 MT 路径不是支持的外部存储单层目录，请先在 MT 内改为默认路径'
    OLD=${OLD:-$SHARED/MT2}
    [ "$OLD" != "$DEST" ] || OLD_IS_DEST=1
    OLD_IS_DEST=${OLD_IS_DEST:-0}
    validate_leaf "${OLD##*/}" || fail '当前 MT 目录名含特殊字符或多层路径，请先在 MT 内改为单层目录'
    is_direct_child "$OLD" "$SHARED" || fail '当前 MT 路径不在共享存储根目录'
    [ ! -L "$OLD" ] || fail '旧 MT 目录是符号链接，已停止'
    [ ! -L "$DEST" ] || fail 'XIAOXIN 是符号链接，已停止'

    if [ "$OLD_IS_DEST" = 0 ] && [ -d "$OLD" ] && [ -e "$DEST" ]; then
        [ -d "$DEST" ] || fail 'XIAOXIN 不是目录，已停止'
        blocker=$(find "$DEST" -mindepth 1 -maxdepth 1 ! -name .recycle -print -quit 2>/dev/null)
        [ -z "$blocker" ] || fail 'XIAOXIN 目录已存在且含其他文件，为保护数据未执行迁移；请先清空或改名后重试'
    fi

    am force-stop "$PKG" >/dev/null 2>&1 || fail '停止 MT 失败'
    TS=$(date +%Y%m%d-%H%M%S)
    BACKUP="$STATE/mt-backup-$PKG-$TS.xml"
    cp -p "$MT_FILE" "$BACKUP" || fail '备份 MT 设置失败'
    cmp -s "$MT_FILE" "$BACKUP" || fail 'MT 设置备份校验失败'

    MOVED=0
    if [ "$OLD_IS_DEST" = 0 ]; then
        if [ -d "$OLD" ]; then
            if [ -e "$DEST" ]; then
                rm -rf "$DEST" || { cp -p "$BACKUP" "$MT_FILE"; fail '无法清理仅含回收站的 XIAOXIN 占位目录'; }
            fi
            if mv "$OLD" "$DEST"; then
                MOVED=1
            else
                [ -e "$DEST" ] || mkdir -p "$DEST" 2>/dev/null
                cp -p "$BACKUP" "$MT_FILE"
                fail '移动 MT2 目录到 XIAOXIN 失败'
            fi
        else
            mkdir -p "$DEST" || { cp -p "$BACKUP" "$MT_FILE"; fail '创建 XIAOXIN 目录失败'; }
        fi
    else
        mkdir -p "$DEST" || fail '创建 XIAOXIN 目录失败'
    fi

    awk -v path="$DEST" '
        /name="mt2_path"/ { next }
        /name="enable_recycle_bin"/ { next }
        /<\/map>/ {
            print "    <boolean name=\"enable_recycle_bin\" value=\"false\" />"
            print "    <string name=\"mt2_path\">" path "</string>"
        }
        { print }
    ' "$MT_FILE" > "$STATE/tmp/mt.new" || { [ "$MOVED" = 0 ] || mv "$DEST" "$OLD"; cp -p "$BACKUP" "$MT_FILE"; fail '生成 MT 配置失败'; }
    if ! cat "$STATE/tmp/mt.new" > "$MT_FILE" || ! grep -Fq "<string name=\"mt2_path\">$DEST</string>" "$MT_FILE"; then
        [ "$MOVED" = 0 ] || mv "$DEST" "$OLD"
        cp -p "$BACKUP" "$MT_FILE"
        fail '写入 MT 配置失败，已回滚目录与设置'
    fi
    rm -f "$MT_FILE.bak"
    printf 'pkg=%s\nprefs=%s\nbackup=%s\nold=%s\ndest=%s\n' "$PKG" "$MT_FILE" "$BACKUP" "$OLD" "$DEST" > "$STATE/mt-undo-$PKG"
    echo "MT 工作目录：$DEST"
    [ "$OLD_IS_DEST" = 1 ] || echo "旧目录内容已迁移：$OLD → $DEST"
    echo '回收站已关闭；其余 MT 设置已保留。请重新打开 MT 查看。'
    echo 'MT2 → XIAOXIN 配置完成。'
}

mt_undo() {
    pick_pkg "$1"
    [ "${2:-}" = CONFIRM ] || fail '需要确认'
    U="$STATE/mt-undo-$PKG"
    [ -f "$U" ] || fail '没有可撤销的 MT 迁移记录'
    # shellcheck disable=SC1090
    . "$U"
    [ -n "${prefs:-}" ] && [ -f "$prefs" ] || fail '迁移备份的 MT 设置文件不存在'
    [ -f "$backup" ] || fail 'MT 设置备份不存在'
    am force-stop "$PKG" >/dev/null 2>&1 || true
    if [ "$old" != "$dest" ]; then
        [ -d "$dest" ] && [ ! -L "$dest" ] || fail '迁移后的 XIAOXIN 目录不存在，无法自动恢复'
        [ ! -e "$old" ] && [ ! -L "$old" ] || fail '旧目录已重新出现，请先手动处理冲突'
        mv "$dest" "$old" || fail '移回旧目录失败'
    fi
    if cat "$backup" > "$prefs" && cmp -s "$backup" "$prefs"; then
        rm -f "$U"
        echo "已恢复 MT 原设置与目录：$old"
    else
        [ "$old" = "$dest" ] || mv "$old" "$dest"
        fail '恢复 MT 设置失败，备份保留'
    fi
}

case "${1:-}" in
    mt-status) shift; mt_status "$@";;
    mt-apply) shift; mt_apply "$@";;
    mt-undo) shift; mt_undo "$@";;
    *) fail '未知 MT 操作';;
esac
