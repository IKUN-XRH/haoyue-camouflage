#!/system/bin/sh
# GPU proxy / VFS post-fs-data hook:
# 1. Label thin user-space graphics proxy libraries as same_process_hal_file for sphal/SELinux.
# 2. If KernelSU has no metamodule mounting vendor overlays, stage proxy libraries directly
#    into writable /vendor/lib64/{hw,egl} overlays (e.g. SQ2 hybrid).
# 3. Load spoof_gpu_vfs.ko (per-UID VFS redirector) if available for the running kernel.

MODDIR="${0%/*}"

stage_proxy() {
    rel="$1"
    dst="/vendor/lib64/$rel"
    src=""
    for cand in "$MODDIR/vendor/lib64/$rel" "$MODDIR/system/vendor/lib64/$rel"; do
        if [ -f "$cand" ]; then
            src="$cand"
            chmod 0644 "$cand" 2>/dev/null
            chcon u:object_r:same_process_hal_file:s0 "$cand" 2>/dev/null
            break
        fi
    done
    [ -n "$src" ] || return 0
    if [ ! -f "$dst" ] || ! cmp -s "$src" "$dst" 2>/dev/null; then
        if cp -f "$src" "$dst" 2>/dev/null; then
            chmod 0644 "$dst" 2>/dev/null
            chcon u:object_r:same_process_hal_file:s0 "$dst" 2>/dev/null
        fi
    fi
}

stage_proxy "hw/vulkan.spoof_proxy.so"
stage_proxy "egl/libEGL_spoof_proxy.so"
stage_proxy "egl/libGLESv2_spoof_proxy.so"

if [ ! -d /sys/module/spoof_gpu_vfs ]; then
    for ko in \
        "/data/adb/device_spoof/lkm/spoof_gpu_vfs.ko" \
        "$MODDIR/lkm/spoof_gpu_vfs.ko"
    do
        if [ -f "$ko" ]; then
            insmod "$ko" 2>/dev/null && break
        fi
    done
fi

mkdir -p /data/adb/device_spoof/logs /data/adb/device_shield 2>/dev/null
chmod 700 /data/adb/device_shield 2>/dev/null

# === KeyMint 早期种子/属性 ===
if [ -f "$MODDIR/submodules/keymint/post-fs-data.sh" ]; then
    sh "$MODDIR/submodules/keymint/post-fs-data.sh" >> /data/adb/device_spoof/logs/keymint-postfs.log 2>&1
fi

# === 全局机型（/data/adb/device_shield/global.prop）===
if [ -f "$MODDIR/bin/shield-post-fs-data.sh" ]; then
    sh "$MODDIR/bin/shield-post-fs-data.sh" >> /data/adb/device_shield/model-boot.log 2>&1
fi
