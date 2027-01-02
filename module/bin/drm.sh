#!/system/bin/sh
MODDIR=${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
STATE=${STATE:-/data/adb/device_shield}
scheme=$1
case "$scheme" in A|B) :;; *) exit 1;;esac
 ok=0;seen=0;failed=0
 # Remove stale copies left by an interrupted injection. Unlinking a mapped
 # library is safe; the process keeps its mapping. Each new copy gets a unique
 # name so two concurrent guard cycles cannot clobber one another.
 find /data/local/tmp -maxdepth 1 -type f -name 'XX_DRM_*.so' -mmin +5 -delete 2>/dev/null
for d in /proc/[0-9]*;do
 cmd=""
 IFS= read -r -d '' cmd 2>/dev/null < "$d/cmdline" || true
 case "$cmd" in *android.hardware.drm*widevine*|*mediadrmserver*) :;; *) continue;; esac
 p=${d##*/};seen=$((seen+1))
 if grep -q "XX_DRM_${scheme}_" "$d/maps" 2>/dev/null;then ok=$((ok+1));continue;fi
 if grep -q 'XX_DRM_[AB]_' "$d/maps" 2>/dev/null;then failed=$((failed+1));echo "旧方案尚未卸载，跳过PID $p";continue;fi
 so="/data/local/tmp/XX_DRM_${scheme}_${p}_$$.so"
 if cp "$MODDIR/lib/drm/DRMID-$scheme.so" "$so" && chmod 755 "$so";then
  chcon u:object_r:shell_data_file:s0 "$so" 2>/dev/null
  "$MODDIR/lib/drm/DRMID-inject" "$p" "$so" 2>&1
  if grep -q "XX_DRM_${scheme}_" "$d/maps" 2>/dev/null;then ok=$((ok+1));rm -f "$so" 2>/dev/null;else failed=$((failed+1));rm -f "$so" 2>/dev/null;fi
 else failed=$((failed+1));fi
done
echo "scheme=$scheme targets=$seen mapped=$ok failures=$failed" > "$STATE/drm.result"
cat "$STATE/drm.result"
[ "$seen" -gt 0 ] && [ "$failed" = 0 ]
