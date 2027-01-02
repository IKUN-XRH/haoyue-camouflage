//! 把多个 Zygisk V4 模块聚合成一个模块入口。
//!
//! 一个模块的 `zygisk/<abi>.so` 只能注册一个 ModuleAbi；这里在 `on_load`
//! 时用 memfd + android_dlopen_ext 加载负载 DSO，复制一份 V4 API 表，
//! 把 `register_module` 换成捕获钩子，最后统一转发 pre/post 回调。
//!
//! companion：聚合器只导出唯一 `zygisk_companion_entry`。负载 target 侧
//! 的 `connectCompanion` 先写 4 字节魔数 + 1 字节 payload 标签，companion
//! 侧读掉标签后把同一 fd 交给对应 payload 的 `zygisk_companion_entry`。
//! 这使 keymint（PIF/StrongBox）与 app_hide（UID filter）的 companion 继续可用。

use std::ffi::{CStr, CString, c_char, c_int, c_long, c_void};
use std::io::Read;
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::os::unix::net::UnixStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, OnceLock};

use jni::EnvUnowned;
use log::{error, warn};
use zygisk_api::api::{V4, ZygiskApi};

const API_V4_TABLE_SIZE: usize = 80;
const API_V4_INSTANCE_OFFSET: usize = 0;
const API_V4_REGISTER_MODULE_OFFSET: usize = 8;
const API_V4_CONNECT_COMPANION_OFFSET: usize = 48;
const API_V4_SET_OPTION_OFFSET: usize = 56;

const _: () = assert!(std::mem::size_of::<zygisk_api::raw::v4::ApiTable>() == API_V4_TABLE_SIZE);

#[repr(C)]
struct V4LayoutProbe {
    this: usize,
    register_module: usize,
    hook_jni: usize,
    plt_hook_register: usize,
    exempt_fd: usize,
    plt_hook_commit: usize,
    connect_companion: usize,
    set_option: usize,
    get_module_dir: usize,
    get_flags: usize,
}
const _: () = assert!(std::mem::offset_of!(V4LayoutProbe, register_module) == API_V4_REGISTER_MODULE_OFFSET);
const _: () = assert!(std::mem::offset_of!(V4LayoutProbe, connect_companion) == API_V4_CONNECT_COMPANION_OFFSET);
const _: () = assert!(std::mem::offset_of!(V4LayoutProbe, set_option) == API_V4_SET_OPTION_OFFSET);

const SYS_MEMFD_CREATE: i64 = 279;
const ANDROID_DLEXT_USE_LIBRARY_FD: u64 = 0x10;
const COMPANION_MAGIC: [u8; 4] = [0xFF, b'D', b'F', b'P'];

#[repr(C)]
struct AndroidDlextInfo {
    flags: u64,
    reserved_addr: *mut c_void,
    reserved_size: usize,
    relro_fd: c_int,
    library_fd: c_int,
    library_fd_offset: i64,
    library_namespace: *mut c_void,
}

#[link(name = "dl")]
unsafe extern "C" {
    fn android_dlopen_ext(filename: *const c_char, flags: c_int, info: *const AndroidDlextInfo) -> *mut c_void;
}

#[link(name = "log")]
unsafe extern "C" {
    fn __android_log_print(prio: c_int, tag: *const c_char, fmt: *const c_char, ...) -> c_int;
}

struct PayloadSpec {
    name: &'static str,
    relative_path: &'static str,
    /// 0 表示无 companion；1=keymint；2=app_hide。
    companion_id: u8,
}

const PAYLOAD_SPECS: &[PayloadSpec] = &[
    PayloadSpec { name: "spoof", relative_path: "payloads/spoof.so", companion_id: 0 },
    PayloadSpec { name: "keymint", relative_path: "payloads/keymint.so", companion_id: 1 },
    PayloadSpec { name: "app_hide", relative_path: "payloads/app_hide.so", companion_id: 2 },
    PayloadSpec { name: "shield", relative_path: "payloads/shield.so", companion_id: 0 },
];

const COMPANION_REL_PATHS: &[(u8, &str)] = &[
    (1, "payloads/keymint.so"),
    (2, "payloads/app_hide.so"),
];

const MODULE_DIR_HINT: &str = "/data/adb/modules/device_spoof";

/// Zygisk API v4 的 ModuleAbi。
#[repr(C)]
#[derive(Clone, Copy)]
pub struct ModuleAbiV4 {
    pub api_version: c_long,
    pub this: *mut c_void,
    pub pre_app: extern "C" fn(*mut c_void, *mut c_void),
    pub post_app: extern "C" fn(*mut c_void, *const c_void),
    pub pre_server: extern "C" fn(*mut c_void, *mut c_void),
    pub post_server: extern "C" fn(*mut c_void, *const c_void),
}
unsafe impl Send for ModuleAbiV4 {}
unsafe impl Sync for ModuleAbiV4 {}

#[derive(Clone, Copy)]
struct RealApi {
    instance: *mut c_void,
    connect_companion: unsafe extern "C" fn(*mut c_void) -> c_int,
    set_option: unsafe extern "C" fn(*mut c_void, c_int),
}
unsafe impl Send for RealApi {}
unsafe impl Sync for RealApi {}

struct Payload {
    abi: ModuleAbiV4,
    /// 预先打开的动态库句柄；永不 dlclose，负载的静态 ModuleAbi 指针必须保持有效。
    _handle: *mut c_void,
    /// 负载拿到的 API 表副本；负载的 RawModule 里保存了它的指针，必须保活。
    _fake_table: Box<[u8]>,
    /// memfd 保持打开，避免部分 linker 在 dlopen 后仍依赖该 fd。
    _memfd: RawFd,
}
unsafe impl Send for Payload {}
unsafe impl Sync for Payload {}

static PAYLOADS: OnceLock<Vec<Payload>> = OnceLock::new();
static CAPTURE: Mutex<Option<ModuleAbiV4>> = Mutex::new(None);
static INITIALIZED: AtomicBool = AtomicBool::new(false);
static REAL_API: OnceLock<RealApi> = OnceLock::new();

/// 直接错误诊断日志：logcat 标签 ZPayload + 追加到 /data/adb/device_spoof/logs/zpayload.log。
/// 与业务日志器解耦，确保 on_load 阶段（日志级别默认 Off、companion 尚未可用）也能看到失败原因。
/// 仅在异常路径调用，正常启动不产生日志，避免刷屏和暴露固定 tag。
pub fn zlog(msg: &str) {
    let line = format!("[pid {}] {msg}", unsafe { libc::getpid() });
    if let Ok(cmsg) = CString::new(line.clone()) {
        unsafe {
            __android_log_print(4, c"ZPayload".as_ptr(), c"%s".as_ptr(), cmsg.as_ptr());
        }
    }
    if let Ok(cpath) = CString::new("/data/adb/device_spoof/logs/zpayload.log") {
        let text = format!("{line}\n");
        unsafe {
            let fd = libc::open(cpath.as_ptr(), libc::O_WRONLY | libc::O_CREAT | libc::O_APPEND | libc::O_CLOEXEC, 0o666);
            if fd >= 0 {
                libc::write(fd, text.as_ptr() as *const c_void, text.len());
                libc::close(fd);
            }
        }
    }
}

fn real_api_from_table(api_table: *const c_void) -> Option<RealApi> {
    if api_table.is_null() { return None; }
    unsafe {
        let words = api_table as *const usize;
        let instance = *words.add(API_V4_INSTANCE_OFFSET / 8) as *mut c_void;
        let connect_companion: unsafe extern "C" fn(*mut c_void) -> c_int =
            std::mem::transmute(*words.add(API_V4_CONNECT_COMPANION_OFFSET / 8));
        let set_option: unsafe extern "C" fn(*mut c_void, c_int) =
            std::mem::transmute(*words.add(API_V4_SET_OPTION_OFFSET / 8));
        Some(RealApi { instance, connect_companion, set_option })
    }
}

/// 捕获负载的 register_module 调用。
unsafe extern "C" fn intercept_register_module(
    _api_table: *const c_void,
    abi: *const ModuleAbiV4,
) -> bool {
    if abi.is_null() { error!("zpayload: null ModuleAbi"); return false; }
    let captured = unsafe { std::ptr::read(abi) };
    if captured.api_version != 4 {
        error!("zpayload: unsupported api_version={}", captured.api_version);
        return false;
    }
    if let Ok(mut slot) = CAPTURE.lock() { *slot = Some(captured); true } else { false }
}

unsafe fn route_connect(id: u8) -> c_int {
    let Some(real) = REAL_API.get() else { return -1; };
    let fd = unsafe { (real.connect_companion)(real.instance) };
    if fd < 0 { return -1; }
    let mut label = [0u8; 5];
    label[..4].copy_from_slice(&COMPANION_MAGIC);
    label[4] = id;
    let n = unsafe { libc::write(fd, label.as_ptr() as *const c_void, label.len()) };
    if n != label.len() as isize {
        error!("zpayload: companion route label write failed");
        unsafe { libc::close(fd) };
        return -1;
    }
    fd
}

unsafe extern "C" fn connect_for_keymint(_this: *mut c_void) -> c_int { unsafe { route_connect(1) } }
unsafe extern "C" fn connect_for_app_hide(_this: *mut c_void) -> c_int { unsafe { route_connect(2) } }
unsafe extern "C" fn connect_none(_this: *mut c_void) -> c_int { -1 }

/// 吞掉 DLCLOSE（否则聚合器被卸载）；FORCE_DENYLIST_UNMOUNT 取并集后转发宿主。
unsafe extern "C" fn route_set_option(_this: *mut c_void, option: c_int) {
    if option == 0 {
        if let Some(real) = REAL_API.get() {
            unsafe { (real.set_option)(real.instance, option) };
        }
    }
}

/// 读取载荷字节：优先用 Zygisk 提供的模块目录 fd（openat），绕过路径/SELinux 差异；
/// 失败再退回绝对路径读取。
fn read_payload_bytes(dirfd: RawFd, module_dir: &str, rel: &str) -> Result<Vec<u8>, String> {
    if dirfd >= 0 {
        if let Ok(crel) = CString::new(rel) {
            let fd = unsafe { libc::openat(dirfd, crel.as_ptr(), libc::O_RDONLY | libc::O_CLOEXEC) };
            if fd >= 0 {
                let mut file = unsafe { std::fs::File::from_raw_fd(fd) };
                let mut buf = Vec::new();
                match file.read_to_end(&mut buf) {
                    Ok(_) => return Ok(buf),
                    Err(e) => zlog(&format!("read via dirfd failed: {rel}: {e}")),
                }
            } else {
                zlog(&format!("openat failed: {rel}: {}", std::io::Error::last_os_error()));
            }
        }
    }
    let path = format!("{module_dir}/{rel}");
    match std::fs::read(&path) {
        Ok(b) => Ok(b),
        Err(e) => { zlog(&format!("read via path failed: {path}: {e}")); Err(e.to_string()) }
    }
}

/// 用 memfd + android_dlopen_ext 加载一个 DSO，返回 (handle, memfd)。
fn open_dso_bytes(name: &str, bytes: &[u8]) -> Result<(*mut c_void, RawFd), String> {
    let cname = CString::new(name).map_err(|e| format!("bad name: {e}"))?;
    let fd = unsafe { libc::syscall(SYS_MEMFD_CREATE, c"spoof_payload".as_ptr(), 0i32) } as c_int;
    if fd < 0 { return Err(format!("memfd_create failed: {}", std::io::Error::last_os_error())); }
    let mut off = 0usize;
    while off < bytes.len() {
        let n = unsafe { libc::write(fd, bytes[off..].as_ptr() as *const c_void, bytes.len() - off) };
        if n <= 0 {
            let e = std::io::Error::last_os_error();
            unsafe { libc::close(fd) };
            return Err(format!("memfd write failed: {e}"));
        }
        off += n as usize;
    }
    unsafe { libc::lseek(fd, 0, libc::SEEK_SET) };
    let info = AndroidDlextInfo {
        flags: ANDROID_DLEXT_USE_LIBRARY_FD,
        reserved_addr: std::ptr::null_mut(),
        reserved_size: 0,
        relro_fd: -1,
        library_fd: fd,
        library_fd_offset: 0,
        library_namespace: std::ptr::null_mut(),
    };
    let handle = unsafe { android_dlopen_ext(cname.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL, &info) };
    if handle.is_null() {
        let err = unsafe {
            let p = libc::dlerror();
            if p.is_null() { "android_dlopen_ext failed".to_string() } else { CStr::from_ptr(p).to_string_lossy().into_owned() }
        };
        unsafe { libc::close(fd) };
        return Err(format!("android_dlopen_ext: {err}"));
    }
    Ok((handle, fd))
}

fn load_payload(
    dirfd: RawFd,
    module_dir: &str,
    spec: &PayloadSpec,
    real_api_table: *const c_void,
    env_raw: *mut jni::sys::JNIEnv,
) -> Result<Payload, String> {
    let path = format!("{module_dir}/{}", spec.relative_path);
    let bytes = match read_payload_bytes(dirfd, module_dir, spec.relative_path) {
        Ok(b) => b,
        Err(e) => {
            let msg = format!("{path}: {e}");
            zlog(&format!("load failed: {msg}"));
            return Err(msg);
        }
    };
    let mut memfd: RawFd = -1;
    let handle = match open_dso_bytes(spec.name, &bytes) {
        Ok((h, fd)) => { memfd = fd; h }
        Err(e) => {
            zlog(&format!("{}: memfd load failed: {e}; trying path dlopen", spec.name));
            let cpath = CString::new(path.clone()).map_err(|e2| format!("bad path: {e2}"))?;
            let h = unsafe { libc::dlopen(cpath.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL) };
            if h.is_null() {
                let msg = format!("{path}: memfd={e}; path dlopen failed");
                zlog(&format!("load failed: {msg}"));
                return Err(msg);
            }
            h
        }
    };
    let sym = unsafe { libc::dlsym(handle, c"zygisk_module_entry".as_ptr()) };
    if sym.is_null() {
        if memfd >= 0 { unsafe { libc::close(memfd); } }
        zlog(&format!("{}: missing zygisk_module_entry", spec.name));
        return Err(format!("{path}: missing zygisk_module_entry"));
    }
    let entry: unsafe extern "C" fn(*mut c_void, *mut jni::sys::JNIEnv) = unsafe { std::mem::transmute(sym) };
    let mut fake_table = vec![0u8; API_V4_TABLE_SIZE].into_boxed_slice();
    unsafe {
        std::ptr::copy_nonoverlapping(real_api_table as *const u8, fake_table.as_mut_ptr(), API_V4_TABLE_SIZE);
        (fake_table.as_mut_ptr().add(API_V4_REGISTER_MODULE_OFFSET) as *mut usize)
            .write(intercept_register_module as *const () as usize);
        let connect_fn: unsafe extern "C" fn(*mut c_void) -> c_int = match spec.companion_id {
            1 => connect_for_keymint,
            2 => connect_for_app_hide,
            _ => connect_none,
        };
        (fake_table.as_mut_ptr().add(API_V4_CONNECT_COMPANION_OFFSET) as *mut usize)
            .write(connect_fn as *const () as usize);
        (fake_table.as_mut_ptr().add(API_V4_SET_OPTION_OFFSET) as *mut usize)
            .write(route_set_option as *const () as usize);
    }
    if let Ok(mut slot) = CAPTURE.lock() { *slot = None; }
    unsafe { entry(fake_table.as_mut_ptr() as *mut c_void, env_raw) };
    let captured = CAPTURE.lock().ok().and_then(|mut s| s.take());
    let Some(abi) = captured else {
        if memfd >= 0 { unsafe { libc::close(memfd); } }
        zlog(&format!("{}: payload did not register V4 module", spec.name));
        return Err(format!("{path}: payload did not register a V4 module"));
    };
    Ok(Payload { abi, _handle: handle, _fake_table: fake_table, _memfd: memfd })
}

pub fn init(api: &ZygiskApi<'_, V4>, env: &EnvUnowned<'_>) {
    if INITIALIZED.swap(true, Ordering::AcqRel) { return; }
    let dirfd = api.get_module_dir();
    let module_dir = if dirfd >= 0 {
        std::fs::read_link(format!("/proc/self/fd/{dirfd}"))
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_else(|_| MODULE_DIR_HINT.to_string())
    } else {
        MODULE_DIR_HINT.to_string()
    };
    let api_table = unsafe { api.dispatch() as *const _ as *const c_void };
    if let Some(real) = real_api_from_table(api_table) {
        let _ = REAL_API.set(real);
    } else {
        zlog("real_api_from_table failed; payload companion routing may not work");
    }
    let env_raw = env.as_raw();
    let mut payloads = Vec::new();
    for spec in PAYLOAD_SPECS {
        match load_payload(dirfd, &module_dir, spec, api_table, env_raw) {
            Ok(p) => payloads.push(p),
            Err(e) => { error!("zpayload: {e}"); zlog(&format!("ERROR: {e}")); }
        }
    }
    if payloads.is_empty() { warn!("zpayload: no payloads loaded"); }
    if payloads.len() != PAYLOAD_SPECS.len() {
        zlog(&format!("partial payload load: {}/{}", payloads.len(), PAYLOAD_SPECS.len()));
    }
    // 关键：不能把 getModuleDir() 返回的目录 fd 或载荷 memfd 留到 on_load 之后。
    // Android zygote/WebView 在 fork 子进程时会 restat 继承的 fd；遇到目录 fd 会
    // 触发致命错误 "Unsupported st_mode for FD 3: DIR" 并杀死 webview_zygote，
    // 导致 KernelSU WebUI 及所有 WebView 空白。载荷已映射完成，句柄本身不需要 fd。
    for p in &mut payloads {
        if p._memfd >= 0 {
            unsafe { libc::close(p._memfd); }
            p._memfd = -1;
        }
    }
    if dirfd >= 0 {
        unsafe { libc::close(dirfd); }
    }
    let _ = PAYLOADS.set(payloads);
}

pub fn pre_app(args: *mut c_void) {
    if let Some(ps) = PAYLOADS.get() { for p in ps { (p.abi.pre_app)(p.abi.this, args); } }
}
pub fn post_app(args: *const c_void) {
    if let Some(ps) = PAYLOADS.get() { for p in ps { (p.abi.post_app)(p.abi.this, args); } }
}
pub fn pre_server(args: *mut c_void) {
    if let Some(ps) = PAYLOADS.get() { for p in ps { (p.abi.pre_server)(p.abi.this, args); } }
}
pub fn post_server(args: *const c_void) {
    if let Some(ps) = PAYLOADS.get() { for p in ps { (p.abi.post_server)(p.abi.this, args); } }
}

/// 若连接开头是 companion 路由标签，读掉标签并把同一 fd 交给对应 payload。
pub fn try_dispatch_companion(stream: &mut UnixStream) -> bool {
    let fd = stream.as_raw_fd();
    let mut header = [0u8; 5];
    let n = unsafe { libc::recv(fd, header.as_mut_ptr() as *mut c_void, header.len(), libc::MSG_PEEK) };
    if n < 5 || header[..4] != COMPANION_MAGIC { return false; }
    let mut consumed = [0u8; 5];
    let n = unsafe { libc::read(fd, consumed.as_mut_ptr() as *mut c_void, consumed.len()) };
    if n != 5 { return true; }
    dispatch_payload_companion(consumed[4], fd);
    true
}

fn dispatch_payload_companion(id: u8, fd: RawFd) {
    let Some((_, rel)) = COMPANION_REL_PATHS.iter().find(|(i, _)| *i == id) else {
        error!("zpayload: unknown companion id {id}");
        zlog(&format!("unknown companion id {id}"));
        return;
    };
    let path = format!("{MODULE_DIR_HINT}/{rel}");
    let bytes = match std::fs::read(&path) { Ok(b) => b, Err(e) => { error!("zpayload: companion read {path}: {e}"); zlog(&format!("companion read {path}: {e}")); return; } };
    let (handle, memfd) = match open_dso_bytes(&format!("companion_{id}"), &bytes) {
        Ok(v) => v, Err(e) => { error!("zpayload: companion load: {e}"); zlog(&format!("companion load id={id}: {e}")); return; } };
    let sym = unsafe { libc::dlsym(handle, c"zygisk_companion_entry".as_ptr()) };
    if sym.is_null() { error!("zpayload: {path}: missing zygisk_companion_entry"); zlog(&format!("companion {path}: missing zygisk_companion_entry")); return; }
    let entry: unsafe extern "C" fn(c_int) = unsafe { std::mem::transmute(sym) };
    unsafe { entry(fd) };
    if unsafe { libc::fcntl(fd, libc::F_GETFD) } >= 0 { unsafe { libc::close(fd) }; }
    let _ = memfd;
    let _ = handle;
}
