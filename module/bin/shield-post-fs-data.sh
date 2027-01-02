#!/system/bin/sh
# Apply a boot-persisted global device profile before the framework starts.
# Values are plain data read from /data/adb/device_shield/global.prop. They are
# never sourced or evaluated. Undo removes the file and returns to native values.
MODDIR=${0%/*}
STATE=/data/adb/device_shield
SRC="$STATE/global.prop"
[ -f "$SRC" ] && [ ! -L "$SRC" ] || exit 0

RP=""
for candidate in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop /data/adb/ap/bin/resetprop; do
    [ -x "$candidate" ] && { RP="$candidate"; break; }
done
if [ -z "$RP" ]; then
    RP=$(command -v resetprop 2>/dev/null)
fi
if [ -z "$RP" ]; then
    echo "皓月: resetprop unavailable; global profile not loaded" >> "$STATE/model-boot.log"
    exit 0
fi

LOADED=0
FAILED=0
while IFS= read -r line; do
    case "$line" in ''|'#'*) continue;; esac
    key=${line%%=*}
    value=${line#*=}
    case "$key" in
        ro.*|persist.*) : ;;
        *) continue ;;
    esac
    case "$key" in
        *[!A-Za-z0-9._-]*) continue ;;
    esac
    [ "${#key}" -le 128 ] || continue
    [ "${#value}" -le 160 ] || continue
    if "$RP" -n "$key" "$value" 2>/dev/null; then
        LOADED=$((LOADED + 1))
    else
        FAILED=$((FAILED + 1))
    fi
done < "$SRC"

printf '%s loaded=%s failed=%s profile=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" \
    "$LOADED" "$FAILED" "$(cat "$STATE/model.selected" 2>/dev/null)" >> "$STATE/model-boot.log"
if [ "$LOADED" -gt 0 ]; then
    cat /proc/sys/kernel/random/boot_id > "$STATE/model.applied_boot" 2>/dev/null
fi
