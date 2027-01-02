#!/system/bin/sh
# 星盾状态回读与设置。Never source untrusted data.
MODDIR=${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
STATE=${STATE:-/data/adb/device_shield}
P="$STATE/protect.conf"
mkdir -p "$STATE"
[ -f "$P" ] || cp "$MODDIR/config/protect.conf" "$P"
fail() { echo "$*" >&2; exit 1; }

running_games() {
    out=""
    while IFS="$(printf '\t')" read -r pkg name server; do
        [ -n "$pkg" ] || continue
        if pidof "$pkg" >/dev/null 2>&1; then
            out="${out}${out:+,}$pkg"
        fi
    done < "$MODDIR/config/games.tsv"
    printf '%s' "$out"
}

case "$1" in
    protect-status)
        cat "$P"
        now=$(date +%s)
        beat=$(cat "$STATE/protect.heartbeat" 2>/dev/null)
        case "$beat" in
            ''|*[!0-9]*) echo 'daemon=0';;
            *) [ $((now - beat)) -lt 25 ] && echo 'daemon=1' || echo 'daemon=0';;
        esac
        mode=$(stat -c %a /mnt/vendor/persist/data 2>/dev/null)
        case "$mode" in 0|000) active=1;; *) active=0;; esac
        echo "device_active=$([ -f "$STATE/persist.mode" ] && [ "$active" = 1 ] && echo 1 || echo 0)"
        echo "device_result=$(cat "$STATE/device.result" 2>/dev/null)"
        echo "kill_result=$(cat "$STATE/kill.result" 2>/dev/null)"
        echo "drm_result=$(cat "$STATE/drm.result" 2>/dev/null)"
        echo "game_running=$(running_games)"
        echo "drmid_set=$([ -s "$STATE/drmid" ] && echo 1 || echo 0)"
        sh "$MODDIR/bin/addons.sh" addon-status
        ;;
    protect-set)
        case "$2:$3" in
            drm:0|drm:1|device:0|device:1|kill:0|kill:1|scheme:A|scheme:B) : ;;
            *) fail '无效的星盾设置';;
        esac
        [ "$4" = CONFIRM ] || fail '需要确认'
        awk -v k="$2" -v v="$3" 'BEGIN{FS="="} $1==k{print k"="v;done=1;next}{print} END{if(!done)print k"="v}' "$P" > "$P.new" && mv "$P.new" "$P" || fail '保存失败'
        chmod 600 "$P" 2>/dev/null
        actual=$(sed -n "s/^$2=//p" "$P" | head -n 1)
        [ "$actual" = "$3" ] || fail '配置回读不一致'
        echo '设置已保存，守护将在约 5 秒内应用。'
        ;;
    protect-logs)
        tail -n 180 "$STATE/protect.log" 2>/dev/null || echo '暂无星盾运行日志'
        ;;
    *)
        fail '未知星盾操作'
        ;;
esac
