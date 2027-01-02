use serde_json::Value;
use std::collections::HashSet;
use std::ffi::CString;
use std::fs;
use std::io::Write;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const MISC_ROOT: &str = "/data/misc";
const STATE: &str = "/data/adb/device_shield";
const MISSING_GAMES: &[&str] = &[
    "com.proxima.dfm",
    "com.garena.game.df",
    "com.tencent.rmcn",
    "com.proximabeta.mf.uamo",
    "com.tw.mf.uamo.kbinstaller",
];
const DETECTORS: &[&str] = &["luna.safe.luna", "com.maple.detect", "com.chunqiunativecheck"];

fn fail(msg: &str) -> ! {
    eprintln!("错误：{msg}");
    std::process::exit(1);
}

fn find_config() -> PathBuf {
    let mut hits = Vec::new();
    let Ok(rd) = fs::read_dir(MISC_ROOT) else { fail("无法读取 /data/misc") };
    for entry in rd.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if !name.starts_with("hide_my_applist") { continue; }
        let p = entry.path();
        if p.is_dir() {
            let cfg = p.join("config.json");
            if cfg.is_file() { hits.push(cfg); }
        }
    }
    match hits.len() {
        1 => hits.remove(0),
        0 => fail("找不到 /data/misc/hide_my_applist_*/config.json，请先在 WebUI 应用应用隐藏预设"),
        n => fail(&format!("找到 {n} 个应用隐藏配置目录，请先清理多余的 hide_my_applist 目录")),
    }
}

fn backup_file(cfg: &Path) -> PathBuf {
    let _ = fs::create_dir_all(STATE);
    let dir = Path::new(STATE).join("app-hide-backups");
    let _ = fs::create_dir_all(&dir);
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_millis();
    let dst = dir.join(format!("modctl-{stamp}-{}.json", std::process::id()));
    if let Err(e) = fs::copy(cfg, &dst) { fail(&format!("备份失败：{e}")); }
    dst
}

fn save_config(cfg: &Path, value: &Value) {
    let tmp = cfg.with_file_name(format!(".config.modctl.{}.tmp", std::process::id()));
    let data = serde_json::to_vec(value).unwrap_or_else(|e| fail(&format!("JSON 序列化失败：{e}")));
    let mut f = fs::File::create(&tmp).unwrap_or_else(|e| fail(&format!("创建临时文件失败：{e}")));
    f.write_all(&data).unwrap_or_else(|e| fail(&format!("写入临时文件失败：{e}")));
    f.sync_all().ok();
    let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
    let c = CString::new(tmp.to_string_lossy().as_bytes()).unwrap();
    unsafe { libc::chown(c.as_ptr(), 1000, 1000); }
    if let Err(e) = fs::rename(&tmp, cfg) { fail(&format!("替换 config.json 失败：{e}")); }
    let _ = fs::set_permissions(cfg, fs::Permissions::from_mode(0o600));
    let c2 = CString::new(cfg.to_string_lossy().as_bytes()).unwrap();
    unsafe { libc::chown(c2.as_ptr(), 1000, 1000); }
    let _ = fs::File::open(cfg).and_then(|f| f.sync_all());
}

fn read_json(cfg: &Path) -> Value {
    let raw = fs::read(cfg).unwrap_or_else(|e| fail(&format!("读取 {} 失败：{e}", cfg.display())));
    let v: Value = serde_json::from_slice(&raw).unwrap_or_else(|e| fail(&format!("config.json 解析失败：{e}")));
    if v.get("configVersion").and_then(Value::as_u64) != Some(95) {
        fail("应用隐藏配置版本不是 95，拒绝修改");
    }
    v
}

fn cmd_counts() {
    let cfg = find_config();
    let v = read_json(&cfg);
    let scope = v.get("scope").and_then(Value::as_object).map(|m| m.len()).unwrap_or(0);
    let black = v.pointer("/templates/黑名单/appList").and_then(Value::as_array).map(|a| a.len()).unwrap_or(0);
    let white = v.pointer("/templates/白名单/appList").and_then(Value::as_array).map(|a| a.len()).unwrap_or(0);
    let uid = v.get("uidFilterEnabled").and_then(Value::as_bool).unwrap_or(false);
    println!("config={}", cfg.display());
    println!("scope={scope} blacklist={black} whitelist={white} uid_filter={uid}");
}

fn cmd_add_missing_games() {
    let cfg = find_config();
    let mut v = read_json(&cfg);
    let base = v.pointer("/scope/com.tencent.tmgp.dfm").cloned().unwrap_or_else(|| fail("找不到 com.tencent.tmgp.dfm 作用域作为模板"));
    let scope = v.get_mut("scope").and_then(Value::as_object_mut).unwrap_or_else(|| fail("scope 不是对象"));
    let mut added = Vec::new();
    for pkg in MISSING_GAMES {
        if !scope.contains_key(*pkg) {
            scope.insert((*pkg).to_string(), base.clone());
            added.push(*pkg);
        }
    }
    if added.is_empty() { println!("5 个缺失游戏作用域已存在，无需修改"); return; }
    let backup = backup_file(&cfg);
    save_config(&cfg, &v);
    println!("added={}", added.join(","));
    println!("backup={}", backup.display());
    println!("请重启目标应用/设备，应用隐藏后端会重新读取配置。");
}

fn cmd_blacklist_detectors() {
    let cfg = find_config();
    let mut v = read_json(&cfg);
    let arr = v.pointer_mut("/templates/黑名单/appList").and_then(Value::as_array_mut).unwrap_or_else(|| fail("找不到 templates.黑名单.appList"));
    let mut have: HashSet<String> = arr.iter().filter_map(Value::as_str).map(|s| s.to_string()).collect();
    let mut added = Vec::new();
    for pkg in DETECTORS {
        if have.insert((*pkg).to_string()) {
            arr.push(Value::String((*pkg).to_string()));
            added.push(*pkg);
        }
    }
    if added.is_empty() { println!("检测器包已全部在黑名单中"); return; }
    let backup = backup_file(&cfg);
    save_config(&cfg, &v);
    println!("added_blacklist={}", added.join(","));
    println!("backup={}", backup.display());
    println!("请重启目标应用/设备使应用隐藏后端重新加载。");
}

fn cmd_uid(args: &[String]) {
    let cfg = find_config();
    let mut v = read_json(&cfg);
    let cur = v.get("uidFilterEnabled").and_then(Value::as_bool).unwrap_or(false);
    if args.first().map(String::as_str).unwrap_or("status") == "status" {
        println!("config={} uidFilterEnabled={cur}", cfg.display());
        return;
    }
    let want = match args.first().map(String::as_str) {
        Some("on") => true,
        Some("off") => false,
        _ => fail("用法: modctl hide-uid status|on|off"),
    };
    if cur == want { println!("uidFilterEnabled 已经是 {want}"); return; }
    let backup = backup_file(&cfg);
    v["uidFilterEnabled"] = Value::Bool(want);
    save_config(&cfg, &v);
    println!("uidFilterEnabled={want} backup={}", backup.display());
    println!("请重启目标应用（或设备）生效；异常时可用 off 关闭。");
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cmd = args.first().map(String::as_str).unwrap_or("");
    match cmd {
        "hide-counts" => cmd_counts(),
        "hide-add-missing-games" => cmd_add_missing_games(),
        "hide-blacklist-detectors" => cmd_blacklist_detectors(),
        "hide-uid" => cmd_uid(&args[1..]),
        _ => {
            eprintln!("用法: modctl hide-counts | hide-add-missing-games | hide-blacklist-detectors | hide-uid status|on|off");
            std::process::exit(2);
        }
    }
}
