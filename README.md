# 皓月伪装（Haoyue Camouflage）

> 基于 Zygisk 的 Android 机型 / CPU / GPU 伪装模块 · **IKUN**

按应用生效：给指定 App 伪装机型、SoC（CPU）和 GPU 信息，支持 GLES / Vulkan，带全中文 WebUI。

- 模块 id：`device_faker`（沿用上游 id，兼容原配置路径 `/data/adb/device_faker/config/config.toml`）
- 模块名：皓月伪装
- 作者：IKUN
- 版本：v1.7.0

## 功能特性

- **机型伪装**：`manufacturer / brand / model / device / product / name / marketname / hardware / board / fingerprint / build_id / android_version / sdk_int / display_id / incremental / security_patch / characteristics` 等字段，同时改写 `android.os.Build` 字段和对应系统属性（含分区变体）
- **CPU (SoC) 伪装**：`soc_model` → `Build.SOC_MODEL` + `ro.soc.model`；用 `custom_props` 还可设置 `ro.soc.manufacturer` 等
- **GPU 伪装**：运行时 Hook OpenGL ES / Vulkan 查询接口
  - OpenGL ES：`glGetString(GL_VENDOR / GL_RENDERER / GL_VERSION)`
  - Vulkan：`vkGetPhysicalDeviceProperties` / `...Properties2` → `deviceName`、`vendorID`、`deviceID`、`driverVersion`
- **COW 属性引擎**：进程私有属性副本伪装（per-process 隔离）
- **其他**：`custom_props`、`dpi`、`hide_maps`、模板、按 `包名@userId` 精确到分身
- **WebUI**：全中文界面，深青配色
- **两种 GPU 后端**：默认 `gpu_backend = "auto"`（无内核模块时回退进程内 GOT hook）；
  另含 LKM 零驻留模式（`df_gpu_vfs.ko` + `proxy/`）的源码


## 已知问题 / 缺点

- **GPU 伪装可能使游戏的着色器缓存失效 → 首次加载明显变慢**
  - 一些游戏会按 GPU 的 `vendorID.deviceID` 命名 Vulkan PSO 着色器缓存（`VulkanProgramBinaryCache/VulkanPSO_….vendorID.deviceID`）。
  - 修改 `gpu_device_id` 后旧缓存不匹配 → 游戏重新编译 PSO 着色器，`资源加载` 阶段（不消耗网络流量的读条）会明显变慢；缓存生成后再次进入通常会恢复。
  - **介意的话：只改 `gpu_renderer` / `gpu_vendor`，不要改 `gpu_device_id`**（缓存 key 保持原 GPU ID，不触发重编译）。
- **CPU / GPU 伪装成更高端机型后**，游戏可能自动抬高画质档位 → 加载的资源更多，加载也会变慢。
- GPU hook 每次 `dlopen` / `android_dlopen_ext` 成功后都会 `patch_all_loaded_elf_gots()` 重新扫描已加载的 ELF 并补 GOT；
  加载阶段 dlopen 频繁时会有额外开销（可优化为只 patch 新加载的 ELF）。
- 仅适用于 Android arm64 + KernelSU（或 KernelSU-Next）+ Zygisk Next；不同 ROM / 游戏版本行为可能有差异。

## 安装

1. KernelSU（或 KernelSU-Next）+ Zygisk Next
2. 刷入 `Releases` 里的模块 zip（或自行 `cargo` 构建）
3. 重启设备；配置：`/data/adb/device_faker/config/config.toml`，或 KernelSU 管理器 → 模块 → 皓月伪装 → WebUI
4. 改配置后只需重启目标 App

## GPU 配置字段

| 字段 | 作用 |
| --- | --- |
| `gpu_renderer`（别名 `gpu`） | GLES `GL_RENDERER` / Vulkan `deviceName` |
| `gpu_vendor` | GLES `GL_VENDOR` |
| `gpu_gl_version` | GLES `GL_VERSION` |
| `gpu_vendor_id` | Vulkan `vendorID`（支持整数或 `0x...`） |
| `gpu_device_id` | Vulkan `deviceID` |
| `gpu_driver_version` | Vulkan `driverVersion` |

全局：`gpu_backend = "hook"`（未加载 `df_gpu_vfs.ko` 时）/ `"lkm"` / `"auto"`。

## 相对上游的修（重要）

`libEGL` 的 `Loader::initialize_api()` 会在 `egl_init_drivers()` 持锁期间 `dlsym(dso, "eglGetProcAddress")`
并逐项调用；原 GPU 分支的 `hooked_dlsym` 把它换成了我们的 hook → hook 调回真 `eglGetProcAddress` →
再次进入 `egl_init_drivers()` → 非递归 mutex 死锁（GLThread 卡在 futex / 白屏）。

修复：`src/gpu_hook.rs` 的 `hooked_dlsym_with_caller` 对 `eglGetProcAddress` 不替换，返回真符号
（直调仍由 GOT Hook 覆盖）。

## 构建

- Rust 1.85+（edition 2024）+ Android NDK（aarch64-linux-android）
- `cargo build --target aarch64-linux-android --release` → `target/.../libzygisk.so`
- WebUI：`cd webui && pnpm install && pnpm run build` → 输出到 `module/webroot/`
- 或 `cargo run -p xtask -- build -r` 一键打包

## 目录

- `src/` Rust 源码（Zygisk 模块）
- `webui/` 中文 WebUI 源码（Vue 3 + Vite）
- `module/` 模块模板（module.prop、config.toml、webroot、zygisk so 等）
- `proxy/`、`lkm/` 零驻留模式（df_gpu_vfs.ko + GLES/EGL/Vulkan 代理）源码
- `docs/` 上游配置文档

## 致谢与许可

- [Seyud/device_faker](https://github.com/Seyud/device_faker)（GPL-3.0-or-later）
- [lhf1a/device_faker_gfx](https://github.com/lhf1a/device_faker_gfx)（GPU 伪装分支，GPL-3.0）
- LSPosed Zygisk Next 等开源项目

本项目沿用 **GPL-3.0-or-later**；保留原 `LICENSE` 与 `NOTICES`。

## 免责声明

仅供学习、研究与个人设备使用；使用造成的后果由使用者自行承担。