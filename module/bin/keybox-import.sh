#!/system/bin/sh
# 导入 Keybox 到 KeyMint（由 WebUI 调用；输入是 base64 文件路径）
# 仅做大小/基本 XML 校验、备份、权限与重启 KeyMint；不打印私钥。
# 同时更新 keybox.xml 与 keybox_strongbox.xml（与安装时默认布局一致）。
umask 077
SRC="${1:-}"
[ -n "$SRC" ] && [ -f "$SRC" ] || { echo "错误：缺少 base64 文件"; exit 1; }
[ "$(id -u)" = 0 ] || { echo "错误：需要 Root"; exit 1; }
TMP=/data/local/tmp/keybox.new.xml
base64 -d "$SRC" > "$TMP" 2>/dev/null || { echo "错误：base64 解码失败"; rm -f "$TMP"; exit 1; }
SIZE=$(wc -c < "$TMP" | tr -d " ")
[ "$SIZE" -gt 0 ] && [ "$SIZE" -le 65536 ] || { echo "错误：Keybox 大小必须 1..65536 字节"; rm -f "$TMP"; exit 1; }
head -c 256 "$TMP" | grep -q "<" || { echo "错误：文件不像 XML"; rm -f "$TMP"; exit 1; }
STAMP=$(date +%Y%m%d-%H%M%S)-$$
for DEST in /data/misc/keystore/key/keybox.xml /data/misc/keystore/key/keybox_strongbox.xml; do
    NAME=${DEST##*/}; BASE=${NAME%.xml}
    if [ -f "$DEST" ]; then cp -p "$DEST" "/data/adb/key/${BASE}.before.$STAMP.xml" 2>/dev/null || true; fi
    cat "$TMP" > "$DEST" || { echo "错误：写入 $DEST 失败"; rm -f "$TMP"; exit 1; }
    chown 1017:1017 "$DEST" 2>/dev/null; chmod 600 "$DEST" 2>/dev/null
    echo "updated=$DEST size=$SIZE"
done
rm -f "$TMP"
touch /data/adb/key/restart.keymint 2>/dev/null
echo "keybox_import=ok size=$SIZE backup=/data/adb/key/keybox.before.$STAMP.xml"
echo "KeyMint 将重启；请稍后用 --webui-get-keybox-state 或 WebUI 验证。"
