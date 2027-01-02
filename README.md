# 皓月

> **免费开源 · 非盈利 · 请勿倒卖**
>
> 本模块由作者免费开源提供，从未授权任何付费售卖。如果你是花钱买到的，说明卖家并非作者；请认准 GitHub 官方仓库。欢迎使用、测试与反馈技术问题。

基于 Zygisk 的 Android 机型 / CPU / GPU 伪装模块，支持 KernelSU（或 KernelSU-Next）+ Zygisk Next，按应用生效，带全中文 WebUI。

[最新版本](https://github.com/IKUN-XRH/haoyue-camouflage/releases/latest) · [问题反馈](https://github.com/IKUN-XRH/haoyue-camouflage/issues) · [GitHub @IKUN-XRH](https://github.com/IKUN-XRH)

![皓月主页](docs/screenshots/home.png)

## 当前版本

- 模块名：**皓月**
- 模块 id：**`device_spoof`**
- 作者：**皓月**（GitHub：[IKUN-XRH](https://github.com/IKUN-XRH)）
- 版本：**v2.1.4**（versionCode `20270112`）
- 平台：Android 10+（minSdk 29）/ arm64
- 运行环境：KernelSU（或 KernelSU-Next）+ **Zygisk Next**（需单独安装，不内嵌）
- 仓库：[IKUN-XRH/haoyue-camouflage](https://github.com/IKUN-XRH/haoyue-camouflage)
- 反馈：[GitHub Issues](https://github.com/IKUN-XRH/haoyue-camouflage/issues)

## 功能

- **机型伪装**：`manufacturer / brand / model / device / product / name / marketname / hardware / board / fingerprint / build_id / android_version / sdk_int / display_id / incremental / security_patch / characteristics` 等字段；同时改写 `android.os.Build` 与对应系统属性（含分区变体）。
- **CPU（SoC）伪装**：`soc_model` → `Build.SOC_MODEL` + `ro.soc.model`；`custom_props` 可设置 `ro.soc.manufacturer` 等。
- **GPU 伪装**：运行时 Hook OpenGL ES / Vulkan 查询接口；支持 `gpu_renderer`、`gpu_vendor`、`gpu_gl_version`、Vulkan `vendorID / deviceID / driverVersion`。
- **按应用生效**：模板、自定义配置，支持 `包名@userId` 精确到分身；改配置后只需重启目标 App。
- **COW 属性引擎**：进程私有属性副本，per-process 隔离。
- **全中文 WebUI**：
  - **主页**：模块信息、GitHub 关注/Star 入口（`IKUN-XRH` + 项目仓库）、问题反馈入口，以及“免费开源 · 非盈利 · 请勿倒卖”提醒。
  - **星盾控制台**：KeyMint 面板常驻顶部 → 日志 → 功能选项行（概览 / 星盾 / 改机型 / 应用隐藏 / KeyMint 快捷 / 清理 / 日志 / 环境隐藏）→ 选中项内容；嵌入面板与主界面统一主题；内容高度随栏目自动收缩，切换长/短页面后不会留下大块空白。
  - **KeyMint 面板**：Keybox、安全补丁、Play Integrity Fix、StrongBox、SOTER、RKP、应用范围、服务诊断与日志（外观已融合进控制台，亮/暗双主题）。
  - **应用隐藏（HMA）**：黑名单/白名单/范围统计与配置；**环境隐藏**：针对常见反作弊检测的进程内环境伪装；**星盾**：DRM/属性基线/心跳与回读。

![问题反馈](docs/screenshots/feedback.png)

## 下载与安装

1. 安装 **KernelSU**（或 KernelSU-Next）和 **Zygisk Next**（本模块不内嵌 Zygisk 实现）。
2. 从 [Releases](https://github.com/IKUN-XRH/haoyue-camouflage/releases/latest) 下载最新模块 ZIP，在 KernelSU 管理器中刷入。
3. 重启设备。
4. 在 KernelSU 管理器 → 模块 → **皓月** → WebUI 中配置；或编辑 `/data/adb/device_spoof/config/config.toml`。
5. 修改配置后重启目标 App 即可生效。

## 数据目录

| 路径 | 用途 |
| --- | --- |
| `/data/adb/device_spoof/config/config.toml` | WebUI 应用配置/模板/日志配置 |
| `/data/adb/device_spoof/logs/` | 运行日志 |
| `/data/adb/device_shield/` | 星盾状态、心跳、保护配置 |
| `/data/adb/key/` | KeyMint 状态；`keydata` 链接指向 `/data/misc/keystore/key` |
| `/data/misc/keystore/key/` | KeyMint Keybox 与 keystore 数据 |
| `/data/misc/hide_my_applist_*` | 应用隐藏后端运行时配置（HMA 固定目录） |

> 从旧命名版本（旧模块 id/旧数据路径）升级前请先完整备份数据；本版本使用功能化命名 `device_spoof`，不会自动恢复旧路径里的配置。

## 问题反馈

- 应用内入口：主页“问题反馈”卡片、主页“皓月”标题下开源提醒里的“反馈问题”、设置 → 帮助与反馈 → 去反馈。
- 反馈表单会要求写明：问题类型、问题标题、问题描述、复现步骤/使用场景，可选填预期结果、实际结果与报错、补充信息；并自动附带模块版本、设备、Android/SDK、WebView 与反馈时间。
- 提交时会打开 GitHub 新建 Issue 页面并预填标题与正文；**需要登录 GitHub 账号**，检查后点击 `Submit new issue` 发布。发布后仓库所有者会在 GitHub 通知收件箱收到。
- 请尽量反馈**技术问题**：现象、复现步骤、实际结果/报错越明确，越方便定位和修复；不要填写账号密码、联系方式、序列号等隐私信息。
- 也可直接在 [Issues](https://github.com/IKUN-XRH/haoyue-camouflage/issues) 新建；请先搜索是否已有相同问题。

## 构建

主模块：

```bash
# 需要 Rust（edition 2024）与 Android NDK（aarch64-linux-android）
cargo build --target aarch64-linux-android --release
# 产物：target/aarch64-linux-android/release/libzygisk.so → module/zygisk/arm64-v8a.so
```

WebUI：

```bash
cd webui
npm ci
npm run type-check
npm run build   # 输出到 ../module/webroot/
```

独立命令行工具：

```bash
# 配置/伪装 CLI
cargo build --manifest-path spoof_cli/Cargo.toml --release
# 模块控制 CLI
cargo build --manifest-path modctl/Cargo.toml --target aarch64-linux-android --release
```

## 仓库说明

- 仓库包含：主模块 Rust 源码（`src/`）、WebUI 源码（`webui/`）与已构建的 `module/webroot/`、模块安装/启动脚本、配置模板、机型模板、KeyMint 子模块脚本与许可证、`modctl/` 与 `spoof_cli/` 源码、历史上游文档（`docs/`、`website/`）。
- **完整可刷入模块 ZIP**（包含 KeyMint/星盾/应用隐藏等预编译载荷与运行文件）通过 [Releases](https://github.com/IKUN-XRH/haoyue-camouflage/releases) 分发；Git 仓库不重复存放全部大体积二进制与第三方载荷。
- 仓库不包含用户运行时配置与个人数据。

## 目录

- `src/`：主模块 Rust 源码（Zygisk）
- `webui/`：中文 WebUI 源码（Vue 3 + Vite + Element Plus）
- `module/`：模块模板与运行脚本；`module/webroot/` 为构建后的 WebUI；`module/submodules/keymint/` 为 KeyMint 子模块脚本/许可证
- `modctl/`、`spoof_cli/`：独立 Rust CLI 源码
- `proxy/`、`lkm/`：LKM 零驻留模式（`spoof_gpu_vfs.ko` + GLES/EGL/Vulkan 代理）源码
- `docs/`、`website/`：上游历史文档与站点（当前安装与功能以本 README 与 Releases 为准）

## 更新记录

- **v2.1.4**（2027-01-02）：主页“皓月”标题下新增“免费开源 · 非盈利 · 请勿倒卖”小字提醒，带“源码 / 反馈问题”入口；GitHub 关注/Star 与问题反馈功能保持。
- **v2.1.3**（2027-01-02）：恢复主页 GitHub 关注/Star 入口（仅保留 GitHub 账号与仓库）；新增问题反馈（GitHub Issues 预填、环境信息自动附带、草稿与复制）。
- **v2.1.2**：修复星盾控制台从长页面（应用）切到短页面（设置）后底部大块空白滚动。
- **v2.1.1**：全链路功能化重命名（`device_spoof` / `device_shield` / `key` 等）、控制台布局重排、KeyMint 面板主题融合。
- **v1.7.0**：历史版本（上游 GPU 分支 + 中文 WebUI）。

## 开源与许可

- 本模块**免费开源、非盈利**，作者未授权任何付费售卖；如你是付费购买，请认准官方仓库并拒绝倒卖。
- 本项目沿用 **GPL-3.0-or-later**；保留原 `LICENSE` 与 `NOTICES`。
- 致谢上游与第三方开源项目：
  - [Seyud/device_faker](https://github.com/Seyud/device_faker)（GPL-3.0-or-later）
  - [lhf1a/device_faker_gfx](https://github.com/lhf1a/device_faker_gfx)（GPU 伪装分支，GPL-3.0）
  - KeyMint 子模块、HideMyApplist（HMA）等预编译组件及其许可证（见 `module/submodules/` 与 `NOTICES`）
  - LSPosed Zygisk Next 等开源项目

## 说明与限制

- 仅适用于 Android arm64 + KernelSU（或 KernelSU-Next）+ Zygisk Next；不同 ROM、系统版本与游戏版本行为可能不同。
- 机型/CPU/GPU 伪装可能影响游戏着色器缓存、画质档位与加载速度；请自行评估。
- KeyMint、应用隐藏等功能的写入类操作（导入 Keybox、PIF、RKP 签发、SOTER、StrongBox 开关、隐藏恢复/导出等）请先备份并自行评估风险；本项目不保证所有机型/ROM/游戏一致。
- 反馈中的技术问题会尽量处理，但不保证全部修复；提交前请确认内容清晰、可复现。
