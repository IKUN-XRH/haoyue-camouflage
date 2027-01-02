#!/system/bin/sh
# 查看/设置某个 App 的 env_hide（只改 device_spoof config.toml）。
# 用法: env-hide.sh status|on|off [package]
# 若该包名还没有 [[apps]] 块，on 会自动追加一个只含 env_hide 的块。
umask 077
op="${1:-status}"
pkg="${2:-com.tencent.tmgp.dfm}"
cfg=/data/adb/device_spoof/config/config.toml
case "$pkg" in ''|*[!A-Za-z0-9._]*) echo "错误：包名格式无效" >&2; exit 1;; esac
[ -f "$cfg" ] || { echo "错误：找不到 $cfg"; exit 1; }
if [ "$op" = status ]; then
    awk -v pkg="$pkg" '
        function finish(   ) {
            if (inapp && matched && !printed) {
                print (got ? "env_hide=" val : "env_hide=false")
                printed=1; found=1
            }
        }
        /^\[\[apps\]\]/ { finish(); inapp=1; matched=0; got=0; val="false"; next }
        /^\[/ { finish(); inapp=0; matched=0; got=0; val="false"; next }
        inapp && $0 ~ "^package[ \t]*=[ \t]*\"" pkg "\"" { matched=1 }
        inapp && matched && $0 ~ "^env_hide[ \t]*=" { got=1; val=$0; sub(/^[^=]*=[ \t]*/,"",val) }
        END { finish(); if (!found) print "env_hide=false (未配置；开启会自动创建应用块)" }
    ' "$cfg"
    exit 0
fi
case "$op" in on) val=true ;; off) val=false ;; *) echo "用法: $0 status|on|off [package]" >&2; exit 1 ;; esac
cp -p "$cfg" "$cfg.before-envhide.$(date +%Y%m%d-%H%M%S).$$" 2>/dev/null || true
tmp="$cfg.tmp.$$"
awk -v pkg="$pkg" -v val="$val" -v create="$( [ "$op" = on ] && echo 1 || echo 0 )" '
    function finish(   ) {
        if (inapp && matched && !done) { print "env_hide = " val; done=1 }
    }
    /^\[\[apps\]\]/ { finish(); inapp=1; matched=0; done=0; print; next }
    /^\[/ { finish(); inapp=0; matched=0; done=0; print; next }
    inapp && $0 ~ "^package[ \t]*=[ \t]*\"" pkg "\"" { matched=1; found=1 }
    inapp && matched && $0 ~ "^env_hide[ \t]*=" {
        if (!done) { print "env_hide = " val; done=1 }
        next
    }
    { print }
    END {
        finish()
        if (!found && create == 1) {
            print ""
            print "[[apps]]"
            print "package = \"" pkg "\""
            print "env_hide = " val
        }
    }
' "$cfg" > "$tmp" || { echo "错误：生成配置失败"; rm -f "$tmp"; exit 1; }
cat "$tmp" > "$cfg" || { echo "错误：写入配置失败"; rm -f "$tmp"; exit 1; }
rm -f "$tmp"; chmod 644 "$cfg" 2>/dev/null
if [ "$op" = on ] && ! grep -q "env_hide[ \t]*=" "$cfg"; then
    echo "错误：写入后未找到 env_hide 字段" >&2; exit 1
fi
echo "已设置 $pkg 的 env_hide=$val；请完全退出并重新打开目标应用。"
