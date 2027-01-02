//! 进程级环境隐藏：seccomp user-notification（arm64 平板版；同一份引擎可 cfg 兼容 x86_64）。
//!
//! 在 syscall 入口拦截目标进程的文件访问：
//! - 对 root/KSU 痕迹（/data/adb、su 表、KSU 管理器包路径）返回 ENOENT
//! - /sys/fs/selinux/enforce 返回 "1\n" 假文件（防 permissive 指纹）
//! - /proc/self/status、/proc/self/mounts 剥离敏感行
//! - /dev/__properties__/* 原始属性区对反作弊线程做同长度脱敏
//! - /proc/self/maps（含 /proc/<pid>/maps、smaps）对反作弊线程过滤自身模块映射
//! - /sys/module 目录枚举对反作弊线程过滤可疑模块名
//!
//! 安全默认：
//! - 仅当 per-app env_hide = true 时安装（默认关闭）。
//! - 默认不伪造 /proc/modules、/proc/config.gz、/proc/iomem、/proc/ioports、
//!   /proc/misc、/proc/interrupts、/proc/bus/input/devices、/proc/cpuinfo 等
//!   （MuMu 那套假文件与真机不一致，会引入新指纹；要启用需自行按真机重新生成）。
//! - 只安装在目标 App 进程当前线程；supervisor 线程在安装前创建，不受过滤影响。
//! - 不挂载、不改系统分区、不修改 guest 库 GOT。
//! - 反作弊线程判定见 is_anticheat_comm：Thread-* / TSS / ACE / MVM / GPM /
//!   turing / xigncode / Security / Guard。

use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

// ── syscall / seccomp 常量（按架构）────────────────────────────────────────
// aarch64 没有 open/stat/lstat/access/readlink：libc 分别走 openat/newfstatat/
// faccessat/readlinkat；getdents64 结构布局与 x86_64 相同。
#[cfg(target_arch = "aarch64")]
mod arch {
    pub const SYS_OPENAT: i64 = 56;
    pub const SYS_OPENAT2: i64 = 437;
    pub const SYS_GETDENTS64: i64 = 61;
    pub const SYS_NEWFSTATAT: i64 = 79;
    pub const SYS_READLINKAT: i64 = 78;
    pub const SYS_FACCESSAT: i64 = 48;
    pub const SYS_FACCESSAT2: i64 = 439;
    pub const SYS_STATX: i64 = 291;
    pub const SYS_SECCOMP: i64 = 277;
    pub const SYS_MEMFD_CREATE: i64 = 279;
    pub const SYS_PROCESS_VM_READV: i64 = 270;
    pub const SYS_PROCESS_VM_WRITEV: i64 = 271;
    pub const AUDIT_ARCH: u32 = 0xC000_00B7; // AUDIT_ARCH_AARCH64
}

#[cfg(target_arch = "x86_64")]
mod arch {
    pub const SYS_OPEN: i64 = 2;
    pub const SYS_STAT: i64 = 4;
    pub const SYS_LSTAT: i64 = 6;
    pub const SYS_ACCESS: i64 = 21;
    pub const SYS_READLINK: i64 = 89;
    pub const SYS_GETDENTS64: i64 = 217;
    pub const SYS_OPENAT: i64 = 257;
    pub const SYS_NEWFSTATAT: i64 = 262;
    pub const SYS_READLINKAT: i64 = 267;
    pub const SYS_FACCESSAT: i64 = 269;
    pub const SYS_STATX: i64 = 332;
    pub const SYS_FACCESSAT2: i64 = 439;
    pub const SYS_OPENAT2: i64 = 437;
    pub const SYS_SECCOMP: i64 = 317;
    pub const SYS_MEMFD_CREATE: i64 = 319;
    pub const SYS_PROCESS_VM_READV: i64 = 310;
    pub const SYS_PROCESS_VM_WRITEV: i64 = 311;
    pub const AUDIT_ARCH: u32 = 0xC000_003E; // AUDIT_ARCH_X86_64
}

#[cfg(not(any(target_arch = "aarch64", target_arch = "x86_64")))]
compile_error!("env_hide supports aarch64 and x86_64 only");

use arch::*;

#[cfg(target_arch = "aarch64")]
const NOTIFY_NRS: &[u32] = &[
    SYS_GETDENTS64 as u32,
    SYS_OPENAT as u32,
    SYS_OPENAT2 as u32,
    SYS_NEWFSTATAT as u32,
    SYS_READLINKAT as u32,
    SYS_FACCESSAT as u32,
    SYS_STATX as u32,
    SYS_FACCESSAT2 as u32,
];

#[cfg(target_arch = "x86_64")]
const NOTIFY_NRS: &[u32] = &[
    SYS_OPEN as u32,
    SYS_STAT as u32,
    SYS_LSTAT as u32,
    SYS_ACCESS as u32,
    SYS_READLINK as u32,
    SYS_GETDENTS64 as u32,
    SYS_OPENAT as u32,
    SYS_OPENAT2 as u32,
    SYS_NEWFSTATAT as u32,
    SYS_READLINKAT as u32,
    SYS_FACCESSAT as u32,
    SYS_STATX as u32,
    SYS_FACCESSAT2 as u32,
];

const PR_SET_NO_NEW_PRIVS: i32 = 38;
const SECCOMP_SET_MODE_FILTER: u32 = 1;
const SECCOMP_FILTER_FLAG_NEW_LISTENER: u32 = 1 << 3;

const SECCOMP_RET_ALLOW: u32 = 0x7fff_0000;
const SECCOMP_RET_USER_NOTIF: u32 = 0x7fc0_0000;
const SECCOMP_USER_NOTIF_FLAG_CONTINUE: u32 = 1;

const SECCOMP_IOCTL_NOTIF_RECV: u64 = 0xC050_2100;
const SECCOMP_IOCTL_NOTIF_SEND: u64 = 0xC018_2101;
const SECCOMP_IOCTL_NOTIF_ADDFD: u64 = 0x4018_2103;

// ── 内核结构（seccomp 结构全架构一致，可直接共享）──────────────────────────
#[repr(C)]
#[derive(Clone, Copy)]
struct SockFilter {
    code: u16,
    jt: u8,
    jf: u8,
    k: u32,
}

#[repr(C)]
struct SockFprog {
    len: u16,
    filter: *const SockFilter,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct SeccompData {
    nr: i32,
    arch: u32,
    instruction_pointer: u64,
    args: [u64; 6],
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct SeccompNotif {
    id: u64,
    pid: u32,
    flags: u32,
    data: SeccompData,
}

#[repr(C)]
#[derive(Default)]
struct SeccompNotifResp {
    id: u64,
    val: i64,
    error: i32,
    flags: u32,
}

#[repr(C)]
#[derive(Default)]
struct SeccompNotifAddfd {
    id: u64,
    flags: u32,
    srcfd: u32,
    newfd: u32,
    newfd_flags: u32,
}

// ── 状态 ──────────────────────────────────────────────────────────────────
static ACTIVE: AtomicBool = AtomicBool::new(false);
static PLANNED: AtomicBool = AtomicBool::new(false);
static LISTENER: AtomicI32 = AtomicI32::new(-1);

const STMT_LD_ABS: u16 = 0x20; // BPF_LD | BPF_W | BPF_ABS
const STMT_JEQ_K: u16 = 0x15; // BPF_JMP | BPF_JEQ | BPF_K
const STMT_RET_K: u16 = 0x06; // BPF_RET | BPF_K

fn stmt(code: u16, k: u32) -> SockFilter {
    SockFilter { code, jt: 0, jf: 0, k }
}
fn jump(code: u16, k: u32, jt: u8, jf: u8) -> SockFilter {
    SockFilter { code, jt, jf, k }
}

/// 是否已在本进程安装环境隐藏。
pub fn is_active() -> bool {
    ACTIVE.load(Ordering::Acquire)
}

/// 在 pre_app_specialize（完成 SELinux specialize 之前）只做标记；
/// 真正的过滤器安装推迟到 post_app_specialize，避免干扰 Zygote 的 setcontext。
pub fn plan() {
    PLANNED.store(true, Ordering::Release);
}

pub fn is_planned() -> bool {
    PLANNED.load(Ordering::Acquire)
}

// ── 工具函数 ──────────────────────────────────────────────────────────────
fn errno() -> i32 {
    std::io::Error::last_os_error().raw_os_error().unwrap_or(0)
}

fn read_tracee_bytes(pid: u32, addr: u64, buf: &mut [u8]) -> bool {
    if addr == 0 || buf.is_empty() {
        return false;
    }
    let local = libc::iovec {
        iov_base: buf.as_mut_ptr() as *mut c_void,
        iov_len: buf.len(),
    };
    let remote = libc::iovec {
        iov_base: addr as *mut c_void,
        iov_len: buf.len(),
    };
    let n = unsafe {
        libc::syscall(
            SYS_PROCESS_VM_READV,
            pid as libc::c_long,
            &local as *const libc::iovec,
            1usize,
            &remote as *const libc::iovec,
            1usize,
            0usize,
        )
    };
    n > 0
}

fn read_tracee_path(pid: u32, addr: u64) -> Option<String> {
    if addr == 0 {
        return None;
    }
    let mut buf = [0u8; 1536];
    if !read_tracee_bytes(pid, addr, &mut buf) {
        return None;
    }
    let end = buf.iter().position(|&b| b == 0)?;
    if end == 0 {
        return None;
    }
    std::str::from_utf8(&buf[..end]).ok().map(|s| s.to_string())
}

fn write_tracee_bytes(pid: u32, addr: u64, data: &[u8]) -> bool {
    if addr == 0 || data.is_empty() {
        return false;
    }
    let local = libc::iovec {
        iov_base: data.as_ptr() as *mut c_void,
        iov_len: data.len(),
    };
    let remote = libc::iovec {
        iov_base: addr as *mut c_void,
        iov_len: data.len(),
    };
    let n = unsafe {
        libc::syscall(
            SYS_PROCESS_VM_WRITEV,
            pid as libc::c_long,
            &local as *const libc::iovec,
            1usize,
            &remote as *const libc::iovec,
            1usize,
            0usize,
        )
    };
    n == data.len() as libc::c_long
}

fn read_proc_comm(pid: u32) -> String {
    std::fs::read_to_string(format!("/proc/{pid}/comm"))
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

fn read_proc_tgid(pid: u32) -> u32 {
    let Ok(s) = std::fs::read_to_string(format!("/proc/{pid}/status")) else {
        return 0;
    };
    for l in s.lines() {
        if let Some(rest) = l.strip_prefix("Tgid:") {
            return rest.trim().parse().unwrap_or(0);
        }
    }
    0
}

/// 反作弊/检测 SDK 的线程名规则：
/// - Java 默认线程名 Thread-N（DFM 的 ACE/Turing 扫描线程实测为 Thread-246/184/177）；
/// - TSS/ACE/MVM/GPM/Turing/xigncode/Security/Guard 等 SDK 线程名。
fn is_anticheat_comm(comm: &str) -> bool {
    let c = comm.trim();
    c.starts_with("Thread-")
        || ["TSS", "ACE", "MVM", "GPM", "turing", "Turing", "xigncode", "XignCode", "Security", "Guard", "guard"]
            .iter()
            .any(|p| c.contains(p))
}

fn norm_path(path: &str) -> &str {
    if path.len() > 1 {
        path.trim_end_matches('/')
    } else {
        path
    }
}

fn make_memfd(data: &[u8]) -> i32 {
    let fd = unsafe {
        libc::syscall(
            SYS_MEMFD_CREATE,
            c"spoof_env".as_ptr() as *const libc::c_char,
            0u32,
        )
    } as i32;
    if fd < 0 {
        return -1;
    }
    let mut off = 0usize;
    while off < data.len() {
        let n = unsafe {
            libc::write(
                fd,
                data[off..].as_ptr() as *const c_void,
                data.len() - off,
            )
        };
        if n <= 0 {
            unsafe { libc::close(fd) };
            return -1;
        }
        off += n as usize;
    }
    unsafe { libc::lseek(fd, 0, libc::SEEK_SET) };
    fd
}

fn respond(fd: i32, id: u64, val: i64, error: i32, flags: u32) {
    let mut resp = SeccompNotifResp {
        id,
        val,
        error,
        flags,
    };
    unsafe {
        libc::ioctl(
            fd,
            SECCOMP_IOCTL_NOTIF_SEND as libc::c_int,
            &mut resp as *mut SeccompNotifResp,
        );
    }
}

fn respond_continue(fd: i32, req: &SeccompNotif) {
    respond(fd, req.id, 0, 0, SECCOMP_USER_NOTIF_FLAG_CONTINUE);
}

fn respond_errno(fd: i32, req: &SeccompNotif, e: i32) {
    respond(fd, req.id, 0, -e, 0);
}

fn serve_bytes(fd: i32, req: &SeccompNotif, data: &[u8]) -> bool {
    let mfd = make_memfd(data);
    if mfd < 0 {
        return false;
    }
    let mut add = SeccompNotifAddfd {
        id: req.id,
        flags: 0,
        srcfd: mfd as u32,
        newfd: 0,
        newfd_flags: 0,
    };
    let newfd = unsafe {
        libc::ioctl(
            fd,
            SECCOMP_IOCTL_NOTIF_ADDFD as libc::c_int,
            &mut add as *mut SeccompNotifAddfd,
        )
    };
    unsafe { libc::close(mfd) };
    if newfd < 0 {
        return false;
    }
    respond(fd, req.id, newfd as i64, 0, 0);
    true
}

// ── 路径规则（arm64 平板策略：只藏 root/KSU 痕迹，不照搬 MuMu 路径）────────
#[derive(Clone, Copy, PartialEq)]
enum Rule {
    Allow,
    Hide,
    /// 真实存在的假文件（如 enforce）：只替换 open 内容，stat 仍走真实文件。
    Fake(&'static [u8]),
    /// 不存在/需伪造 stat 的假文件（如启用后的 /proc/modules）：open+stat 都伪造。
    FakeProc(&'static [u8]),
    /// 原始属性区：仅反作弊线程 open 时清洗。
    PropsAnti,
    /// /proc/<pid>/status：剥离 x86 专属行。
    Status,
    /// /proc/<pid>/mounts|mountinfo：剥离 VM/KSU 挂载行。
    Mounts,
}

/// /sys/fs/selinux/enforce 固定返回 1（permissive=1 是 root 指纹）。
const FAKE_ENFORCE: &[u8] = b"1\n";

/// 默认关闭 /proc 假文件（/proc/modules、config.gz、iomem、cpuinfo 等）。
/// 真机上的这些内容与 MuMu guest 不一致，直接照搬会新增指纹；确认要启用时
/// 按平板内核/机型重新生成数据后再打开。
const FAKE_PROC_ENABLED: bool = false;
const FAKE_MODULES: &[u8] = b"f2fs 73728 5 - Live 0x0000000000000000 (O)\nqmi_wwan 380928 1 f2fs, Live 0x0000000000000000 (O)\n";

const SU_PATHS: &[&str] = &[
    "/system/bin/su",
    "/system/xbin/su",
    "/sbin/su",
    "/data/local/su",
    "/data/local/bin/su",
    "/su/bin/su",
    "/product/bin/su",
    "/odm/bin/su",
    "/apex/com.android.art/bin/su",
    "/apex/com.android.runtime/bin/su",
    "/debug_ramdisk/su",
];

/// KernelSU / KernelSU-Next / SukiSU / APatch 管理器与包路径片段。
const ROOT_PKG_MARKERS: &[&str] = &[
    "/me.weishu.kernelsu",
    "/com.rifsxd.ksunext",
    "/com.sukisu.ultra",
    "/me.bmax.apatch",
    "/sukisu",
    "/apatch",
];

fn is_proc_status(path: &str) -> bool {
    if path == "/proc/self/status" || path == "/proc/thread-self/status" {
        return true;
    }
    if let Some(rest) = path.strip_prefix("/proc/")
        && let Some(pid) = rest.strip_suffix("/status")
        && !pid.is_empty()
        && pid.chars().all(|c| c.is_ascii_digit())
    {
        return true;
    }
    false
}

fn is_proc_mounts(path: &str) -> bool {
    matches!(path, "/proc/mounts" | "/proc/self/mounts" | "/proc/thread-self/mounts")
        || (path.starts_with("/proc/")
            && (path.ends_with("/mounts") || path.ends_with("/mountinfo"))
            && path
                .strip_prefix("/proc/")
                .and_then(|r| r.split('/').next())
                .is_some_and(|p| p.chars().all(|c| c.is_ascii_digit())))
}

fn is_hidden_always(path: &str) -> bool {
    let p = norm_path(path);
    // /data/adb 是 KernelSU/Magisk 数据根：/data/adb/modules、/data/adb/ksu、
    // /data/adb/ap、/data/adb/lspd、/data/adb/ksud 等一并覆盖。
    if p == "/data/adb" || p.starts_with("/data/adb/") {
        return true;
    }
    if SU_PATHS.contains(&p) {
        return true;
    }
    if ROOT_PKG_MARKERS.iter().any(|m| p.contains(m)) {
        return true;
    }
    false
}

fn fake_for(path: &str) -> Option<Rule> {
    let p = norm_path(path);
    match p {
        "/sys/fs/selinux/enforce" => Some(Rule::Fake(FAKE_ENFORCE)),
        "/proc/modules" if FAKE_PROC_ENABLED => Some(Rule::FakeProc(FAKE_MODULES)),
        _ => None,
    }
}

fn classify(path: &str) -> Rule {
    let p = norm_path(path);
    if p.starts_with("/dev/__properties__/") {
        return Rule::PropsAnti;
    }
    if is_proc_status(p) {
        return Rule::Status;
    }
    if is_proc_mounts(p) {
        return Rule::Mounts;
    }
    if is_hidden_always(p) {
        return Rule::Hide;
    }
    if let Some(rule) = fake_for(p) {
        return rule;
    }
    Rule::Allow
}

// ── 动态内容清洗 ──────────────────────────────────────────────────────────
fn resolve_self_path(path: &str, tgid: u32) -> String {
    if tgid == 0 {
        return path.to_string();
    }
    if let Some(rest) = path.strip_prefix("/proc/self/") {
        return format!("/proc/{tgid}/{rest}");
    }
    if let Some(rest) = path.strip_prefix("/proc/thread-self/") {
        return format!("/proc/{tgid}/{rest}");
    }
    if path == "/proc/self" {
        return format!("/proc/{tgid}");
    }
    path.to_string()
}

fn sanitize_status(raw: &[u8]) -> Vec<u8> {
    let s = String::from_utf8_lossy(raw);
    let mut out = String::with_capacity(s.len());
    for line in s.lines() {
        if line.starts_with("Speculation_Store_Bypass:") || line.starts_with("SpeculationIndirectBranch:") {
            continue;
        }
        out.push_str(line);
        out.push('\n');
    }
    out.into_bytes()
}

fn bad_mount_target(t: &str) -> bool {
    t == "/mnt/vm"
        || t.starts_with("/mnt/vm/")
        || t == "/mnt/installer"
        || t.starts_with("/mnt/installer/")
        || t == "/mnt/androidwritable"
        || t.starts_with("/mnt/androidwritable/")
        || t == "/data/adb"
        || t.starts_with("/data/adb/")
}

fn sanitize_mounts(raw: &[u8], mountinfo: bool) -> Vec<u8> {
    let s = String::from_utf8_lossy(raw);
    let mut out = String::with_capacity(s.len());
    for line in s.lines() {
        let mut it = line.split_whitespace();
        let target = if mountinfo {
            it.nth(4)
        } else {
            let _src = it.next();
            it.next()
        };
        if target.is_some_and(bad_mount_target) {
            continue;
        }
        out.push_str(line);
        out.push('\n');
    }
    out.into_bytes()
}

fn replace_same_len(buf: &mut [u8], from: &[u8], to: &[u8]) {
    if from.is_empty() || from.len() != to.len() || buf.len() < from.len() {
        return;
    }
    let mut i = 0usize;
    while i + from.len() <= buf.len() {
        if &buf[i..i + from.len()] == from {
            buf[i..i + from.len()].copy_from_slice(to);
            i += from.len();
        } else {
            i += 1;
        }
    }
}

/// 原始属性区同长度脱敏表（arm64 平板：只处理 root/KSU 痕迹）。
///
/// 限制：只做等长替换；被伪装机型字段（model/brand/fingerprint 等）与真机值
/// 长度不同，无法靠本表改写，需要后续解析 prop_info 或对反作弊线程整区拒绝。
/// 替换表按「长串优先」排列，避免长串被短串先拆坏。
const SCRUB_PAIRS: &[(&[u8], &[u8])] = &[
    (b"me.weishu.kernelsu", b"com.android.system"),
    (b"com.rifsxd.ksunext", b"com.google.android"),
    (b"com.sukisu.ultra", b"com.android.core"),
    (b"me.bmax.apatch", b"com.google.sec"),
    (b"ro.kernelsu", b"ro.wireless"),
    (b"KernelSU-Next", b"Wireless-Next"),
    (b"kernelsu-next", b"wireless-next"),
    (b"SukiSU-Ultra", b"System-Ultra"),
    (b"sukisu-ultra", b"system-ultra"),
    (b"KernelSU", b"Wireless"),
    (b"kernelsu", b"wireless"),
    (b"KSU-Next", b"Wireless"),
    (b"ksu-next", b"wireless"),
    (b"ksunext", b"android"),
    (b"SukiSU", b"System"),
    (b"sukisu", b"system"),
    (b"APatch", b"System"),
    (b"apatch", b"system"),
    (b"Weishu", b"Google"),
    (b"weishu", b"google"),
    (b"Magisk", b"Vendor"),
    (b"magisk", b"vendor"),
    (b"daemonsu", b"wireless"),
];

fn scrub_props(raw: &[u8]) -> Vec<u8> {
    let mut buf = raw.to_vec();
    for (from, to) in SCRUB_PAIRS {
        replace_same_len(&mut buf, from, to);
    }
    buf
}

// ── getdents 过滤（仅反作弊线程；arm64 只保留 /sys/module 可疑模块名）──────
fn dir_should_hide(dir: &str, name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    match norm_path(dir) {
        "/sys/module" => ["kernelsu", "ksu", "susfs", "apatch", "kpatch"]
            .iter()
            .any(|k| lower.contains(k)),
        _ => false,
    }
}

fn dir_filtered(dir: &str) -> bool {
    norm_path(dir) == "/sys/module"
}

fn parse_dirents(buf: &[u8], dir: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(buf.len());
    let mut off = 0usize;
    while off + 19 <= buf.len() {
        let reclen = u16::from_ne_bytes([buf[off + 16], buf[off + 17]]) as usize;
        if reclen < 19 || off + reclen > buf.len() {
            break;
        }
        let name_end = buf[off + 19..off + reclen]
            .iter()
            .position(|&b| b == 0)
            .map(|n| off + 19 + n)
            .unwrap_or(off + reclen);
        let name = String::from_utf8_lossy(&buf[off + 19..name_end]);
        if !dir_should_hide(dir, &name) {
            out.extend_from_slice(&buf[off..off + reclen]);
        }
        off += reclen;
    }
    out
}

// ── maps/smaps 过滤（仅反作弊线程；只删自身模块/root 痕迹行）───────────────
fn suspicious_map_line(line: &str) -> bool {
    line.contains("/data/adb/")
        || line.contains("device_spoof")
        || line.contains("zygisk")
        || line.contains("libzygisk")
        || line.contains("memfd:spoof_env")
}

fn filter_own_maps(raw: &[u8], smaps: bool) -> Vec<u8> {
    let s = String::from_utf8_lossy(raw);
    let mut out = Vec::with_capacity(raw.len());
    if !smaps {
        for line in s.lines() {
            if !suspicious_map_line(line) {
                out.extend_from_slice(line.as_bytes());
                out.push(b'\n');
            }
        }
    } else {
        let mut keep = false;
        for line in s.lines() {
            let bytes = line.as_bytes();
            let is_header = !bytes.is_empty()
                && bytes[0].is_ascii_hexdigit()
                && line.contains('-')
                && line.contains(' ');
            if is_header {
                keep = !suspicious_map_line(line);
            }
            if keep {
                out.extend_from_slice(line.as_bytes());
                out.push(b'\n');
            }
        }
    }
    out
}

/// 是否为 maps/smaps 路径（self/thread-self、/proc/<pid>、/proc/<pid>/task/<tid>）。
fn is_self_maps(path: &str) -> bool {
    if matches!(
        path,
        "/proc/self/maps" | "/proc/thread-self/maps" | "/proc/self/smaps" | "/proc/thread-self/smaps"
    ) {
        return true;
    }
    let Some(rest) = path.strip_prefix("/proc/") else {
        return false;
    };
    let parts: Vec<&str> = rest.split('/').collect();
    let digit = |s: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_digit());
    match parts.as_slice() {
        [pid, "maps" | "smaps"] => digit(pid),
        ["self" | "thread-self", "task", tid, "maps" | "smaps"] => digit(tid),
        [pid, "task", tid, "maps" | "smaps"] => digit(pid) && digit(tid),
        _ => false,
    }
}

/// maps 路径是否属于本进程（含本进程任意线程的 tid）。
fn maps_is_own(path: &str) -> bool {
    if path.starts_with("/proc/self/") || path.starts_with("/proc/thread-self/") {
        return true;
    }
    let Some(rest) = path.strip_prefix("/proc/") else {
        return false;
    };
    let first = rest.split('/').next().unwrap_or("");
    if first.is_empty() || !first.chars().all(|c| c.is_ascii_digit()) {
        return false;
    }
    let Ok(pid) = first.parse::<u32>() else {
        return false;
    };
    let my = std::process::id();
    pid == my || read_proc_tgid(pid) == my
}

// ── 架构相关：参数位置 / open/stat 判定 / fake stat ────────────────────────
#[cfg(target_arch = "aarch64")]
fn path_arg(_nr: i64, args: &[u64; 6]) -> u64 {
    // aarch64 被拦的 openat/openat2/newfstatat/readlinkat/faccessat/statx
    // 路径都在 args[1]；不存在 open/stat/lstat/access/readlink 的 args[0] 特例。
    args[1]
}

#[cfg(target_arch = "x86_64")]
fn path_arg(nr: i64, args: &[u64; 6]) -> u64 {
    match nr {
        SYS_OPEN | SYS_STAT | SYS_LSTAT | SYS_ACCESS | SYS_READLINK => args[0],
        _ => args[1],
    }
}

#[cfg(target_arch = "aarch64")]
fn is_open_nr(nr: i64) -> bool {
    matches!(nr, SYS_OPENAT | SYS_OPENAT2)
}

#[cfg(target_arch = "x86_64")]
fn is_open_nr(nr: i64) -> bool {
    matches!(nr, SYS_OPEN | SYS_OPENAT | SYS_OPENAT2)
}

#[cfg(target_arch = "aarch64")]
fn is_stat_nr(nr: i64) -> bool {
    matches!(nr, SYS_NEWFSTATAT | SYS_STATX)
}

#[cfg(target_arch = "x86_64")]
fn is_stat_nr(nr: i64) -> bool {
    matches!(nr, SYS_NEWFSTATAT | SYS_STAT | SYS_LSTAT | SYS_STATX)
}

/// aarch64 struct stat（asm-generic，128 字节）：
/// st_dev@0 u64, st_ino@8 u64, st_mode@16 u32, st_nlink@20 u32, st_uid@24 u32,
/// st_gid@28 u32, st_rdev@32 u64, __pad1@40 u64, st_size@48 i64,
/// st_blksize@56 i32, __pad2@60 i32, st_blocks@64 i64, ...
#[cfg(target_arch = "aarch64")]
fn fill_fake_stat(size: u64) -> [u8; 128] {
    let mut st = [0u8; 128];
    st[8..16].copy_from_slice(&1u64.to_ne_bytes()); // st_ino
    st[16..20].copy_from_slice(&((libc::S_IFREG | 0o644) as u32).to_ne_bytes()); // st_mode
    st[20..24].copy_from_slice(&1u32.to_ne_bytes()); // st_nlink
    st[48..56].copy_from_slice(&(size as i64).to_ne_bytes()); // st_size
    st[56..60].copy_from_slice(&4096i32.to_ne_bytes()); // st_blksize
    st
}

/// x86_64 struct stat（144 字节）：st_mode@24、st_nlink@16、st_size@48、st_blksize@56。
#[cfg(target_arch = "x86_64")]
fn fill_fake_stat(size: u64) -> [u8; 144] {
    let mut st = [0u8; 144];
    st[8..16].copy_from_slice(&1u64.to_ne_bytes()); // st_ino
    st[16..24].copy_from_slice(&1u64.to_ne_bytes()); // st_nlink
    st[24..28].copy_from_slice(&((libc::S_IFREG | 0o644) as u32).to_ne_bytes()); // st_mode
    st[48..56].copy_from_slice(&(size as i64).to_ne_bytes()); // st_size
    st[56..64].copy_from_slice(&4096u64.to_ne_bytes()); // st_blksize
    st
}

// ── 通知处理 ──────────────────────────────────────────────────────────────
struct Supervisor {
    listener: i32,
    comm_cache: Mutex<HashMap<u32, String>>,
}

impl Supervisor {
    fn comm(&self, pid: u32) -> String {
        if let Ok(c) = self.comm_cache.lock()
            && let Some(v) = c.get(&pid)
        {
            return v.clone();
        }
        let v = read_proc_comm(pid);
        if let Ok(mut c) = self.comm_cache.lock() {
            if c.len() > 512 {
                c.clear();
            }
            c.insert(pid, v.clone());
        }
        v
    }

    fn anti(&self, pid: u32) -> bool {
        is_anticheat_comm(&self.comm(pid))
    }

    fn handle(&self, req: &SeccompNotif) {
        let nr = req.data.nr as i64;
        if nr == SYS_GETDENTS64 {
            self.handle_getdents(req);
            return;
        }
        let ptr = path_arg(nr, &req.data.args);
        let Some(path) = read_tracee_path(req.pid, ptr) else {
            respond_continue(self.listener, req);
            return;
        };
        if !path.starts_with('/') {
            // 相对路径（dirfd + 相对名）不解析；检测 SDK 的扫描均为绝对路径。
            respond_continue(self.listener, req);
            return;
        }
        if is_self_maps(&path) {
            if self.anti(req.pid) && maps_is_own(&path) && is_open_nr(nr) {
                self.handle_maps(req, &path);
            } else {
                respond_continue(self.listener, req);
            }
            return;
        }
        match classify(&path) {
            Rule::Allow => respond_continue(self.listener, req),
            Rule::Hide => respond_errno(self.listener, req, libc::ENOENT),
            Rule::Fake(data) => {
                if is_open_nr(nr) {
                    if !serve_bytes(self.listener, req, data) {
                        respond_errno(self.listener, req, libc::EACCES);
                    }
                } else {
                    respond_continue(self.listener, req);
                }
            }
            Rule::FakeProc(data) => {
                if is_open_nr(nr) {
                    if !serve_bytes(self.listener, req, data) {
                        respond_errno(self.listener, req, libc::EACCES);
                    }
                } else if is_stat_nr(nr) {
                    self.respond_fake_stat(req, nr, data.len() as u64);
                } else {
                    respond_continue(self.listener, req);
                }
            }
            Rule::PropsAnti => {
                if !self.anti(req.pid) || !is_open_nr(nr) {
                    respond_continue(self.listener, req);
                    return;
                }
                let Ok(raw) = std::fs::read(&path) else {
                    respond_continue(self.listener, req);
                    return;
                };
                let data = scrub_props(&raw);
                if data == raw {
                    respond_continue(self.listener, req);
                } else if !serve_bytes(self.listener, req, &data) {
                    respond_errno(self.listener, req, libc::EACCES);
                }
            }
            Rule::Status => {
                if !is_open_nr(nr) {
                    respond_continue(self.listener, req);
                    return;
                }
                let tgid = read_proc_tgid(req.pid);
                let real = resolve_self_path(&path, tgid);
                match std::fs::read(&real) {
                    Ok(raw) => {
                        let data = sanitize_status(&raw);
                        if data == raw {
                            respond_continue(self.listener, req);
                        } else if !serve_bytes(self.listener, req, &data) {
                            respond_continue(self.listener, req);
                        }
                    }
                    Err(_) => respond_continue(self.listener, req),
                }
            }
            Rule::Mounts => {
                if !is_open_nr(nr) {
                    respond_continue(self.listener, req);
                    return;
                }
                let tgid = read_proc_tgid(req.pid);
                let real = resolve_self_path(&path, tgid);
                let mountinfo = real.ends_with("/mountinfo");
                match std::fs::read(&real) {
                    Ok(raw) => {
                        let data = sanitize_mounts(&raw, mountinfo);
                        if data == raw {
                            respond_continue(self.listener, req);
                        } else if !serve_bytes(self.listener, req, &data) {
                            respond_continue(self.listener, req);
                        }
                    }
                    Err(_) => respond_continue(self.listener, req),
                }
            }
        }
    }

    fn handle_maps(&self, req: &SeccompNotif, path: &str) {
        let smaps = path.ends_with("/smaps");
        match std::fs::read(path) {
            Ok(raw) => {
                let data = filter_own_maps(&raw, smaps);
                if data == raw {
                    respond_continue(self.listener, req);
                } else if !serve_bytes(self.listener, req, &data) {
                    respond_continue(self.listener, req);
                }
            }
            Err(_) => respond_continue(self.listener, req),
        }
    }

    fn respond_fake_stat(&self, req: &SeccompNotif, nr: i64, size: u64) {
        if nr == SYS_STATX {
            let p = req.data.args[4];
            if p == 0 {
                respond_errno(self.listener, req, libc::EFAULT);
                return;
            }
            let mut stx = [0u8; 256];
            // struct statx: mask@0 u32, blksize@4 u32, nlink@16 u32, uid@20,
            // gid@24, mode@28 u16, ino@32 u64, size@40 u64；全架构一致。
            stx[0..4].copy_from_slice(&0x7ffu32.to_ne_bytes());
            stx[4..8].copy_from_slice(&4096u32.to_ne_bytes());
            stx[16..20].copy_from_slice(&1u32.to_ne_bytes());
            stx[28..30].copy_from_slice(&(libc::S_IFREG | 0o644).to_ne_bytes());
            stx[40..48].copy_from_slice(&size.to_ne_bytes());
            if write_tracee_bytes(req.pid, p, &stx) {
                respond(self.listener, req.id, 0, 0, 0);
            } else {
                respond_errno(self.listener, req, libc::EFAULT);
            }
            return;
        }
        let statbuf = {
            #[cfg(target_arch = "x86_64")]
            {
                if nr == SYS_NEWFSTATAT {
                    req.data.args[2]
                } else if nr == SYS_STAT || nr == SYS_LSTAT {
                    req.data.args[1]
                } else {
                    0
                }
            }
            #[cfg(target_arch = "aarch64")]
            {
                if nr == SYS_NEWFSTATAT {
                    req.data.args[2]
                } else {
                    0
                }
            }
        };
        if statbuf == 0 {
            respond(self.listener, req.id, 0, 0, 0);
            return;
        }
        let st = fill_fake_stat(size);
        if write_tracee_bytes(req.pid, statbuf, &st) {
            respond(self.listener, req.id, 0, 0, 0);
        } else {
            respond_errno(self.listener, req, libc::EFAULT);
        }
    }

    fn handle_getdents(&self, req: &SeccompNotif) {
        // 只对反作弊/扫描线程过滤目录；ART/应用主线程保持真实枚举。
        if !self.anti(req.pid) {
            respond_continue(self.listener, req);
            return;
        }
        let fd = req.data.args[0] as i32;
        let dirp = req.data.args[1];
        let count = req.data.args[2] as usize;
        if dirp == 0 || count == 0 || count > (1 << 20) {
            respond_continue(self.listener, req);
            return;
        }
        let my_pid = std::process::id();
        let tgid = read_proc_tgid(req.pid);
        if tgid != my_pid {
            // 子进程 fd 表不同；不冒险改动，保持原行为。
            respond_continue(self.listener, req);
            return;
        }
        let fdlink = format!("/proc/self/fd/{fd}");
        let Ok(target) = std::fs::read_link(&fdlink) else {
            respond_continue(self.listener, req);
            return;
        };
        let target = target.to_string_lossy().to_string();
        if !dir_filtered(&target) {
            respond_continue(self.listener, req);
            return;
        }
        let mut buf = vec![0u8; count];
        let n = unsafe {
            libc::syscall(
                SYS_GETDENTS64,
                fd as libc::c_long,
                buf.as_mut_ptr() as *mut c_void,
                count as libc::c_long,
            )
        };
        if n <= 0 {
            if n < 0 {
                respond_continue(self.listener, req);
            } else {
                respond(self.listener, req.id, 0, 0, 0);
            }
            return;
        }
        let raw = &buf[..n as usize];
        let filtered = parse_dirents(raw, &target);
        if write_tracee_bytes(req.pid, dirp, &filtered) {
            respond(self.listener, req.id, filtered.len() as i64, 0, 0);
        } else {
            // 写回失败：退回原始数据已被消费的语义。返回 EIO 让调用方重试/失败。
            respond_errno(self.listener, req, libc::EIO);
        }
    }
}

// ── 过滤器安装与 supervisor 入口 ─────────────────────────────────────────
fn install_filter() -> i32 {
    let mut f = Vec::with_capacity(4 + NOTIFY_NRS.len() * 2);
    f.push(stmt(STMT_LD_ABS, 4)); // seccomp_data.arch
    f.push(jump(STMT_JEQ_K, AUDIT_ARCH, 1, 0));
    f.push(stmt(STMT_RET_K, SECCOMP_RET_ALLOW));
    f.push(stmt(STMT_LD_ABS, 0)); // seccomp_data.nr
    for &nr in NOTIFY_NRS {
        f.push(jump(STMT_JEQ_K, nr, 0, 1));
        f.push(stmt(STMT_RET_K, SECCOMP_RET_USER_NOTIF));
    }
    f.push(stmt(STMT_RET_K, SECCOMP_RET_ALLOW));
    let prog = SockFprog {
        len: f.len() as u16,
        filter: f.as_ptr(),
    };
    let r = unsafe { libc::prctl(PR_SET_NO_NEW_PRIVS, 1u64, 0u64, 0u64, 0u64) };
    if r != 0 {
        return -1;
    }
    unsafe {
        libc::syscall(
            SYS_SECCOMP,
            SECCOMP_SET_MODE_FILTER as libc::c_long,
            SECCOMP_FILTER_FLAG_NEW_LISTENER as libc::c_long,
            &prog as *const SockFprog,
        ) as i32
    }
}

/// supervisor 线程名伪装成普通 Java 工作线程（Thread-N），避免固定线程名成为指纹。
fn supervisor_thread_name() -> String {
    format!("Thread-{}", 120 + (std::process::id() % 80))
}

fn supervisor_main() {
    let mut fd = -1i32;
    for _ in 0..2000 {
        fd = LISTENER.load(Ordering::Acquire);
        if fd >= 0 {
            break;
        }
        thread::sleep(Duration::from_millis(2));
    }
    if fd < 0 {
        return;
    }
    let sup = Arc::new(Supervisor {
        listener: fd,
        comm_cache: Mutex::new(HashMap::new()),
    });
    loop {
        let mut req = SeccompNotif::default();
        let rc = unsafe {
            libc::ioctl(
                fd,
                SECCOMP_IOCTL_NOTIF_RECV as libc::c_int,
                &mut req as *mut SeccompNotif,
            )
        };
        if rc < 0 {
            let e = errno();
            if e == libc::EINTR {
                continue;
            }
            break;
        }
        sup.handle(&req);
    }
}

/// 安装环境隐藏；成功返回 true。必须在所有模块自身文件操作完成后调用。
pub fn install() -> bool {
    if is_active() {
        return true;
    }
    LISTENER.store(-1, Ordering::Release);
    // 必须在安装过滤器之前创建 supervisor，否则它也会被过滤。
    let builder = thread::Builder::new().name(supervisor_thread_name());
    if builder.spawn(supervisor_main).is_err() {
        return false;
    }
    let fd = install_filter();
    if fd < 0 {
        return false;
    }
    LISTENER.store(fd, Ordering::Release);
    ACTIVE.store(true, Ordering::Release);
    true
}

/// 调试自检：验证 seccomp supervisor 是否按预期拦截 `/data/adb`。
/// 返回 (/data/adb 的 errno 或 0, /system/build.prop 的 errno 或 0)。
/// 调用方必须已在当前线程安装过滤器；supervisor 线程未被过滤。
pub fn self_test() -> (i32, i32) {
    fn probe(path: &std::ffi::CStr) -> i32 {
        let fd = unsafe { libc::open(path.as_ptr(), libc::O_RDONLY | libc::O_CLOEXEC) };
        if fd >= 0 {
            unsafe { libc::close(fd) };
            0
        } else {
            std::io::Error::last_os_error().raw_os_error().unwrap_or(-1)
        }
    }
    (probe(c"/data/adb"), probe(c"/system/build.prop"))
}
