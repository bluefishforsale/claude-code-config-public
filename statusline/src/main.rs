//! Claude Code statusline. It renders every second in every open session
//! (refreshInterval 1, for the busy animation), so start-up is most of its cost:
//! the Python version spent ~16ms of its ~29ms CPU just starting the interpreter.
//! No forks on the render path, and slow counts are cached.

mod text;

use serde_json::{Map, Value, json};
use std::collections::BTreeSet;
use std::fs;
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom, Write};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};
use text::*;

const COUNTS_TTL: f64 = 60.0;
const TRACK: i64 = 10; // pacman track length
const TAIL_BYTES: u64 = 256 * 1024;
const EDIT_TOOLS: [&str; 4] = ["Edit", "Write", "MultiEdit", "NotebookEdit"];
const AGENT_DONE_SHOW: f64 = 300.0; // a finished sub-agent stays listed 5 min, so you see it land
const AGENT_STALL: f64 = 60.0; // no transcript write this long: flagged stalled
const AGENT_GONE: f64 = 3600.0; // unfinished but silent this long: its session died, drop it
const AGENT_MAX: usize = 6;
const MIN_COL: usize = 34;
const GUTTER: &str = " \x1b[2m┃\x1b[0m "; // its own glyph, so it can't be confused with SEP inside a cell

// ── small fs and json helpers: every failure reads as "absent" ───────────────
fn read(p: &Path) -> Option<String> {
    fs::read(p)
        .ok()
        .map(|b| String::from_utf8_lossy(&b).into_owned())
}

fn read_json(p: &Path) -> Value {
    read(p)
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or(Value::Null)
}

fn epoch(t: SystemTime) -> f64 {
    t.duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn mtime(p: &Path) -> Option<f64> {
    fs::metadata(p).ok()?.modified().ok().map(epoch)
}

fn write_atomic(p: &Path, body: &str) {
    let tmp = PathBuf::from(format!("{}.{}", p.display(), std::process::id()));
    if fs::write(&tmp, body).is_ok() && fs::rename(&tmp, p).is_err() {
        let _ = fs::remove_file(&tmp);
    }
}

fn at<'a>(v: &'a Value, keys: &[&str]) -> Option<&'a Value> {
    keys.iter().try_fold(v, |v, k| v.as_object()?.get(*k))
}

fn s_at<'a>(v: &'a Value, keys: &[&str]) -> &'a str {
    at(v, keys).and_then(Value::as_str).unwrap_or("")
}

fn f_at(v: &Value, keys: &[&str]) -> Option<f64> {
    at(v, keys).and_then(Value::as_f64)
}

fn truthy(v: Option<&Value>) -> bool {
    match v {
        None | Some(Value::Null) => false,
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_f64() != Some(0.0),
        Some(Value::String(s)) => !s.is_empty(),
        Some(Value::Array(a)) => !a.is_empty(),
        Some(Value::Object(o)) => !o.is_empty(),
    }
}

// Python's str(): a string as is, anything else as JSON
fn as_text(v: Option<&Value>, default: &str) -> String {
    match v {
        Some(Value::String(s)) if !s.is_empty() => s.clone(),
        Some(v) if truthy(Some(v)) => v.to_string(),
        _ => default.to_string(),
    }
}

fn num_text(v: Option<&Value>) -> String {
    match v {
        Some(Value::Number(n)) => n.to_string(),
        _ => "0".to_string(),
    }
}

// ── paths, lexical like Python's os.path ─────────────────────────────────────
fn join(a: &str, b: &str) -> String {
    if b.starts_with('/') || a.is_empty() {
        b.to_string()
    } else if a.ends_with('/') {
        format!("{a}{b}")
    } else {
        format!("{a}/{b}")
    }
}

fn dirname(p: &str) -> &str {
    match p.rfind('/') {
        Some(0) => "/",
        Some(i) => &p[..i],
        None => "",
    }
}

fn basename(p: &str) -> &str {
    p.rsplit('/').next().unwrap_or(p)
}

fn normpath(p: &str) -> String {
    let abs = p.starts_with('/');
    let mut parts: Vec<&str> = Vec::new();
    for seg in p.split('/') {
        match seg {
            "" | "." => {}
            ".." if parts.last().is_some_and(|l| *l != "..") => {
                parts.pop();
            }
            ".." if abs => {}
            s => parts.push(s),
        }
    }
    let body = parts.join("/");
    match (abs, body.is_empty()) {
        (true, _) => format!("/{body}"),
        (false, true) => ".".to_string(),
        (false, false) => body,
    }
}

fn realpath(p: &str) -> String {
    fs::canonicalize(p)
        .map(|r| r.to_string_lossy().into_owned())
        .unwrap_or_else(|_| normpath(p))
}

// ── git, read from .git directly (each `git` fork cost ~10ms) ────────────────
struct Git {
    top: String,
    gitdir: String,
    common: String,
    branch: String,
}

fn git_info(start: &str) -> Option<Git> {
    let mut d = start;
    let gitdir = loop {
        if d.is_empty() || d == "/" {
            return None;
        }
        let g = join(d, ".git");
        let gp = Path::new(&g);
        if gp.is_dir() {
            break g;
        }
        if gp.is_file() {
            let line = read(gp).unwrap_or_default();
            let line = line.trim();
            let rest = line.strip_prefix("gitdir:")?;
            break normpath(&join(d, rest.trim()));
        }
        d = dirname(d);
    };
    let cd = read(&Path::new(&gitdir).join("commondir")).unwrap_or_default();
    let common = match cd.trim() {
        "" => gitdir.clone(),
        cd => normpath(&join(&gitdir, cd)),
    };
    let head = read(&Path::new(&gitdir).join("HEAD")).unwrap_or_default();
    let head = head.trim();
    let branch = match head.strip_prefix("ref: refs/heads/") {
        Some(b) => b.to_string(),
        None => head.chars().take(7).collect(),
    };
    Some(Git {
        top: d.to_string(),
        gitdir,
        common,
        branch,
    })
}

fn tty_cols() -> usize {
    // Claude Code doesn't always set COLUMNS; the terminal itself still knows
    let Ok(f) = fs::File::open("/dev/tty") else {
        return 0;
    };
    let mut ws: libc::winsize = unsafe { std::mem::zeroed() };
    // SAFETY: TIOCGWINSZ writes one winsize into a struct we own, on an fd we hold open.
    let rc = unsafe {
        libc::ioctl(
            std::os::fd::AsRawFd::as_raw_fd(&f),
            libc::TIOCGWINSZ,
            &mut ws,
        )
    };
    if rc == 0 { ws.ws_col as usize } else { 0 }
}

fn fmt_daytime(v: Option<&Value>) -> String {
    let Some(e) = v.and_then(Value::as_f64) else {
        return String::new();
    };
    let t = e as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    // SAFETY: localtime_r fills a tm we own from a time_t we own; it is the re-entrant form.
    if unsafe { libc::localtime_r(&t, &mut tm) }.is_null() {
        return String::new();
    }
    const DAYS: [&str; 7] = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"];
    let day = DAYS.get(tm.tm_wday as usize).unwrap_or(&"?");
    format!("{day}@{:02}{:02}", tm.tm_hour, tm.tm_min)
}

struct Ctx {
    now: f64,
    claude: PathBuf,
    cache: PathBuf,
    data: Value,
    cwd: String,
    project: String, // git top, else cwd: where Claude Code files the project's memory
    sid: String,
    transcript: String,
    pct: Option<i64>,
    scan: Map<String, Value>,
}

impl Ctx {
    fn get(&self, keys: &[&str]) -> Option<&Value> {
        at(&self.data, keys)
    }

    fn c(&self, name: &str) -> PathBuf {
        self.cache.join(name)
    }

    // ── transcript tail: whether an Esc ended the turn ───────────────────────
    fn interrupted(&self) -> bool {
        // an Esc fires no Stop hook, so the busy flag would stay up; the transcript knows
        let Ok(mut f) = fs::File::open(&self.transcript) else {
            return false;
        };
        let size = f.metadata().map(|m| m.len()).unwrap_or(0);
        let mut buf = Vec::new();
        if f.seek(SeekFrom::Start(size.saturating_sub(TAIL_BYTES)))
            .is_err()
            || f.read_to_end(&mut buf).is_err()
        {
            return false;
        }
        let text = String::from_utf8_lossy(&buf);
        let mut lines: Vec<&str> = text.lines().collect();
        if size > TAIL_BYTES && !lines.is_empty() {
            lines.remove(0);
        }
        for ln in lines.iter().rev().take(400) {
            if !ln.contains(r#""type":"user""#) && !ln.contains(r#""type":"assistant""#) {
                continue;
            }
            let Ok(e) = serde_json::from_str::<Value>(ln) else {
                continue;
            };
            match s_at(&e, &["type"]) {
                "assistant" => return false,
                "user" => {}
                _ => continue,
            }
            let content = at(&e, &["message", "content"]);
            let texts: Vec<&str> = match content {
                Some(Value::String(s)) => vec![s.as_str()],
                Some(Value::Array(a)) => a
                    .iter()
                    .filter(|c| s_at(c, &["type"]) == "text")
                    .map(|c| s_at(c, &["text"]))
                    .collect(),
                _ => vec![],
            };
            return texts
                .iter()
                .any(|t| t.starts_with("[Request interrupted by user"));
        }
        false
    }

    fn scan_transcript(&mut self) {
        // Session totals the payload doesn't carry: output tokens (its
        // context_window.total_output_tokens is the latest response only) and the set
        // of files edited. Reads only the bytes added since the last render and keeps
        // the running state per session; a shrunk or different file starts over.
        if self.sid.is_empty() || !Path::new(&self.transcript).is_file() {
            return;
        }
        let mut st = match read_json(&self.c("statusline_tps").join(&self.sid)) {
            Value::Object(m) => m,
            _ => Map::new(),
        };
        let size = fs::metadata(&self.transcript).map(|m| m.len()).unwrap_or(0);
        let off0 = st.get("off").and_then(Value::as_u64).unwrap_or(0);
        if st.get("transcript").and_then(Value::as_str) != Some(&self.transcript) || size < off0 {
            st = Map::new();
            st.insert("transcript".into(), json!(self.transcript));
        }
        let mut off = st.get("off").and_then(Value::as_u64).unwrap_or(0);
        let mut edited: BTreeSet<String> = st
            .get("edited")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|v| v.as_str().map(String::from))
                    .collect()
            })
            .unwrap_or_default();
        let mut done = st.get("done").and_then(Value::as_i64).unwrap_or(0);
        let mut cur = st.get("cur").cloned().unwrap_or(Value::Null);
        let mut cur_n = st.get("cur_n").and_then(Value::as_i64).unwrap_or(0);
        if let Ok(mut f) = fs::File::open(&self.transcript)
            && f.seek(SeekFrom::Start(off)).is_ok()
        {
            // line by line, not one read: a first scan of a multi-MB transcript
            // otherwise holds all of it in memory at once
            let mut r = BufReader::new(f);
            let mut raw = Vec::new();
            loop {
                raw.clear();
                if r.read_until(b'\n', &mut raw).unwrap_or(0) == 0 || raw.last() != Some(&b'\n') {
                    break; // EOF, or half-written: leave it for next time
                }
                off += raw.len() as u64;
                if !raw.windows(11).any(|w| w == br#""assistant""#) {
                    continue;
                }
                let Ok(v) = serde_json::from_slice::<Value>(&raw) else {
                    continue;
                };
                let Some(m) = v.get("message").filter(|m| m.is_object()) else {
                    continue;
                };
                // each content block of a message repeats its usage: count a message once, at its max
                let mid = m.get("id").cloned().unwrap_or(Value::Null);
                let n = f_at(m, &["usage", "output_tokens"]).unwrap_or(0.0) as i64;
                if mid != cur {
                    done += cur_n;
                    cur = mid;
                    cur_n = 0;
                }
                cur_n = cur_n.max(n);
                for c in m
                    .get("content")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                {
                    if s_at(c, &["type"]) != "tool_use" || !EDIT_TOOLS.contains(&s_at(c, &["name"]))
                    {
                        continue;
                    }
                    let p = match s_at(c, &["input", "file_path"]) {
                        "" => s_at(c, &["input", "notebook_path"]),
                        p => p,
                    };
                    if !p.is_empty() {
                        edited.insert(p.to_string());
                    }
                }
            }
        }
        st.insert("off".into(), json!(off));
        st.insert("done".into(), json!(done));
        st.insert("cur".into(), cur);
        st.insert("cur_n".into(), json!(cur_n));
        st.insert("edited".into(), json!(edited));
        self.scan = st;
    }

    fn save_scan(&self) {
        if self.sid.is_empty() || self.scan.is_empty() {
            return;
        }
        let dir = self.c("statusline_tps");
        let _ = fs::create_dir_all(&dir);
        write_atomic(
            &dir.join(&self.sid),
            &Value::Object(self.scan.clone()).to_string(),
        );
    }

    // ── cells ────────────────────────────────────────────────────────────────
    fn speed_cell(&mut self) -> Option<String> {
        let api_ms = f_at(&self.data, &["cost", "total_api_duration_ms"]).filter(|&v| v != 0.0)?;
        let out = (self.scan.get("done").and_then(Value::as_i64).unwrap_or(0)
            + self.scan.get("cur_n").and_then(Value::as_i64).unwrap_or(0)) as f64;
        if out == 0.0 {
            return None;
        }
        // "last" is the rate across the API time added since the previous change
        let prev_out = self.scan.get("out").and_then(Value::as_f64);
        let prev_ms = self
            .scan
            .get("api_ms")
            .and_then(Value::as_f64)
            .unwrap_or(0.0);
        if let Some(po) = prev_out
            && out > po
            && api_ms > prev_ms
        {
            self.scan.insert(
                "last".into(),
                json!((out - po) / ((api_ms - prev_ms) / 1000.0)),
            );
        }
        self.scan.insert("out".into(), json!(out as i64));
        self.scan.insert("api_ms".into(), json!(api_ms));
        let mut s = format!(
            "{CYAN}SPEED:{R} {WHITE}{:.0} tok/s{R} {DIM}avg{R}",
            out / (api_ms / 1000.0)
        );
        if let Some(last) = self.scan.get("last").and_then(Value::as_f64) {
            s += &format!(" {DIM}· last{R} {WHITE}{last:.0}{R}");
        }
        Some(s)
    }

    fn files_cell(&self) -> Option<String> {
        let added = self.get(&["cost", "total_lines_added"]);
        let removed = self.get(&["cost", "total_lines_removed"]);
        let n = self
            .scan
            .get("edited")
            .and_then(Value::as_array)
            .map_or(0, Vec::len);
        if n == 0 && !truthy(added) && !truthy(removed) {
            return None;
        }
        Some(format!(
            "{GREEN}FILES:{R} {WHITE}{n}{R} edited {GREEN}+{}{R} {RED}-{}{R}",
            num_text(added),
            num_text(removed)
        ))
    }

    fn model_cell(&self) -> Option<String> {
        let name = match s_at(&self.data, &["model", "display_name"]) {
            "" => s_at(&self.data, &["model", "id"]),
            n => n,
        };
        let name = clean(name);
        if name.is_empty() {
            return None;
        }
        let mut s = format!("{CYAN}MODEL:{R} {WHITE}{name}{R}");
        let effort = clean(s_at(&self.data, &["effort", "level"]));
        if !effort.is_empty() {
            s += &format!("{SEP}{DIM}effort{R} {MAGENTA}{effort}{R}");
        }
        if self.get(&["thinking", "enabled"]) == Some(&Value::Bool(false)) {
            s += &format!("{SEP}{DIM}no thinking{R}");
        }
        Some(s)
    }

    fn slow_counts(&self) -> (i64, i64, i64) {
        let path = self.c("statusline_counts.json");
        let c = read_json(&path);
        let n = |k| c.get(k).and_then(Value::as_i64).unwrap_or(0);
        if self.now - c.get("at").and_then(Value::as_f64).unwrap_or(0.0) < COUNTS_TTL {
            return (n("sk"), n("wf"), n("hk"));
        }
        let cl = &self.claude;
        let wf = workflow_count(&cl.join("projects"));
        let mut hk = count_files(&cl.join("hooks"));
        for name in ["settings.json", "settings.local.json"] {
            hk += hook_entries(&read_json(&cl.join(name)));
        }
        let plugins = read_json(&cl.join("plugins").join("installed_plugins.json"));
        for installs in at(&plugins, &["plugins"])
            .and_then(Value::as_object)
            .into_iter()
            .flat_map(|o| o.values())
        {
            for inst in installs.as_array().into_iter().flatten() {
                let ip = s_at(inst, &["installPath"]);
                if ip.is_empty() || !Path::new(ip).is_dir() {
                    continue;
                }
                let mut pj = PathBuf::from(join(ip, ".claude-plugin/plugin.json"));
                if !pj.is_file() {
                    pj = PathBuf::from(join(ip, "plugin.json"));
                }
                let f = match read_json(&pj).get("hooks") {
                    Some(Value::String(d)) if !d.is_empty() => {
                        join(ip, d.strip_prefix("./").unwrap_or(d))
                    }
                    _ => join(ip, "hooks/hooks.json"),
                };
                hk += hook_entries(&read_json(Path::new(&f)));
            }
        }
        let sk = count_dirs(&cl.join("skills"));
        let _ = fs::create_dir_all(&self.cache);
        write_atomic(
            &path,
            &json!({"at": self.now, "sk": sk, "wf": wf, "hk": hk}).to_string(),
        );
        (sk, wf, hk)
    }

    fn cc_cell(&self) -> String {
        let (sk, wf, hk) = self.slow_counts();
        let sk_local = if self.cwd.is_empty() {
            0
        } else {
            count_dirs(&Path::new(&self.cwd).join(".claude/skills"))
        };
        let v = clean(s_at(&self.data, &["version"]));
        let v = if v.is_empty() { "N/A".to_string() } else { v };
        format!(
            "{CYAN}CC:{R} {WHITE}{v}{R}{SEP}{CYAN}SK:{R} {WHITE}{sk}{R}🌐 {WHITE}{sk_local}{R}🏠{SEP}\
             {CYAN}WF:{R} {WHITE}{wf}{R}{SEP}{CYAN}HK:{R} {WHITE}{hk}{R}"
        )
    }

    fn context_cell(&self, bar_w: i64) -> Option<String> {
        let pct = self.pct?;
        let filled = pct * bar_w / 100;
        let rl = RAMP.len() as i64 - 1;
        let mut bar = String::new();
        for i in 0..bar_w {
            if i < filled {
                bar += &c256(ramp(i * rl / (bar_w - 1)));
                bar.push('━');
            } else {
                bar += &c256(236);
                bar.push('─');
            }
        }
        Some(format!(
            "{CYAN}CONTEXT:{R} {bar}{R} {}{pct:>3}%{R}",
            c256(ramp(pct * rl / 100))
        ))
    }

    fn use_cell(&self) -> Option<String> {
        let mut parts = Vec::new();
        for (label, key) in [("5h", "five_hour"), ("wk", "seven_day")] {
            let Some(p) = f_at(&self.data, &["rate_limits", key, "used_percentage"]) else {
                continue;
            };
            let p = p.round_ties_even() as i64;
            let reset = fmt_daytime(self.get(&["rate_limits", key, "resets_at"]));
            parts.push(format!(
                "{DIM}{label}{R} {}{p}%{R} {DIM}↻{reset}{R}",
                pct_color(p)
            ));
        }
        if parts.is_empty() {
            return None;
        }
        let dur = (f_at(&self.data, &["cost", "total_duration_ms"]).unwrap_or(0.0) / 1000.0).floor()
            as i64;
        if dur >= 3600 {
            parts.push(format!("{DIM}{}h{R}", dur / 3600));
        } else if dur > 0 {
            parts.push(format!("{DIM}{}m{R}", dur / 60));
        }
        Some(format!("{CYAN}USE:{R} {}", parts.join(SEP)))
    }

    // Claude Code's own memory: markdown files in
    // projects/<slug>/memory/, the slug being the project path with every
    // non-alphanumeric char turned into '-'.
    fn mem_cell(&self) -> String {
        let slug: String = self
            .project
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
            .collect();
        let dir = self.claude.join("projects").join(slug).join("memory");
        let n = fs::read_dir(dir).map_or(0, |d| {
            d.flatten()
                .filter(|e| e.path().extension().is_some_and(|x| x == "md"))
                .count()
        });
        format!("{CYAN}MEM:{R} md{SEP}{n} notes")
    }

    fn learning_cell(&self) -> Option<String> {
        // all-time totals, then one sparkline of the daily average score over the last
        // 14 days (one bar a day, newest right); per-window averages got cut off.
        // A retro that left suggestions to review flags them first, so they get read.
        const DAYS: usize = 14;
        let flag = self
            .claude
            .join("RETRO-SUGGESTIONS.md")
            .is_file()
            .then(|| format!("{ORANGE}⚑ RETRO-SUGGESTIONS.md{R}"));
        let Some(log) = read(&self.claude.join("learning.jsonl")) else {
            return flag.map(|f| format!("{CYAN}LEARN:{R} {f}"));
        };
        let flag = flag.map_or(String::new(), |f| format!("{f}{SEP}"));
        let (mut n, mut imp) = (0, 0);
        let mut buck: Vec<Vec<f64>> = vec![Vec::new(); DAYS];
        for line in log.lines() {
            let Ok(e) = serde_json::from_str::<Value>(line) else {
                continue;
            };
            if matches!(e.get("score"), None | Some(Value::Null)) {
                continue;
            }
            n += 1;
            if truthy(e.get("improved")) {
                imp += 1;
            }
            let ts = if truthy(e.get("ts")) {
                e.get("ts")
            } else {
                e.get("timestamp")
            };
            let (Some(sc), Some(ts)) = (f_at(&e, &["score"]), ts.and_then(Value::as_f64)) else {
                continue;
            };
            let ago = ((self.now - ts) / 86400.0).floor() as i64;
            if ago < DAYS as i64 {
                buck[DAYS - 1 - ago.max(0) as usize].push(sc);
            }
        }
        let rl = RAMP.len() as f64 - 1.0;
        let mut spark = String::new();
        for b in &buck {
            if b.is_empty() {
                spark += &format!("{}╌{R}", c256(236));
                continue;
            }
            let m = b.iter().sum::<f64>() / b.len() as f64;
            let color = ramp(((10.0 - m) / 10.0 * rl) as i64);
            let bar = BARS[((m / 10.0 * 7.0) as i64).clamp(0, 7) as usize];
            spark += &format!("{}{bar}{R}", c256(color));
        }
        Some(format!(
            "{CYAN}LEARN:{R} {flag}{ORANGE}{n}{R}{SEP}{ORANGE}{imp}↑{R}{SEP}{spark} {DIM}{DAYS}d{R}"
        ))
    }

    fn activity_cell(&self) -> String {
        let started = if self.sid.is_empty() {
            None
        } else {
            mtime(&self.c("busy").join(&self.sid))
        };
        let Some(started) = started.filter(|_| !self.interrupted()) else {
            return format!("{DIM}■ IDLE{R}");
        };
        let sec = self.now as i64;
        let pos = sec.rem_euclid(TRACK);
        let mouth = if sec % 2 == 0 { "ᗧ" } else { "●" };
        let track = format!(
            "{}{YELLOW}{mouth}{R}{DIM}{}{R}",
            " ".repeat(pos as usize),
            "·".repeat((TRACK - pos - 1) as usize)
        );
        let mut s = format!(
            "{YELLOW}▶ BUSY{R} {track} {DIM}turn{R} {}",
            fmt_dur(self.now - started)
        );
        // no transcript write for a while is the sign of a hang; the animation alone isn't
        if let Some(last) = mtime(Path::new(&self.transcript))
            && self.now - last >= 15.0
        {
            let q = self.now - last;
            let col = if q >= 120.0 { RED } else { ORANGE };
            s += &format!(" {col}quiet {}{R}", fmt_dur(q));
        }
        s
    }

    fn agent_cells(&self) -> Vec<String> {
        // Claude Code writes <session>/subagents/agent-*.meta.json beside each
        // sub-agent's own transcript: type, task description, and finished:true at the end
        let Some(base) = self.transcript.strip_suffix(".jsonl") else {
            return vec![];
        };
        let Ok(entries) = fs::read_dir(Path::new(base).join("subagents")) else {
            return vec![];
        };
        let mut rows: Vec<(u8, f64, String)> = Vec::new();
        for ent in entries.flatten() {
            let meta = ent.path();
            let name = ent.file_name().to_string_lossy().into_owned();
            let Some(stem) = name.strip_suffix(".meta.json") else {
                continue;
            };
            let Some(s) = read(&meta) else { continue };
            let Ok(m) = serde_json::from_str::<Value>(if s.is_empty() { "{}" } else { &s }) else {
                continue;
            };
            let Some(st) = fs::metadata(meta.with_file_name(format!("{stem}.jsonl")))
                .or_else(|_| fs::metadata(&meta))
                .ok()
            else {
                continue;
            };
            let start = st.created().map(epoch).unwrap_or(st.ctime() as f64);
            let last = st.modified().map(epoch).unwrap_or(start).max(start);
            let quiet = self.now - last;
            let (mark, rank, dur) = if truthy(m.get("finished")) {
                if quiet > AGENT_DONE_SHOW {
                    continue;
                }
                (format!("{GREEN}✓{R}"), 2, last - start)
            } else if quiet > AGENT_GONE {
                continue;
            } else if quiet >= AGENT_STALL {
                (format!("{ORANGE}⚠{R}"), 0, self.now - start)
            } else {
                (format!("{CYAN}▶{R}"), 1, self.now - start)
            };
            let typ = clean(&as_text(m.get("agentType"), "agent"));
            let desc = clean(&as_text(m.get("description"), "?"));
            rows.push((
                rank,
                start,
                format!("{mark} {DIM}{typ}{R} {desc}{SEP}{}", fmt_dur(dur.max(0.0))),
            ));
        }
        rows.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.total_cmp(&b.1)));
        rows.into_iter().map(|r| r.2).collect()
    }
}

/// Three cells on the shared gutters, the first two left-aligned and the third right.
fn grid_row(cells: [String; 3], colw: usize) -> String {
    let [a, b, c] = cells;
    let row = format!(
        "{}{GUTTER}{}{GUTTER}{}",
        pad(&a, colw),
        pad(&b, colw),
        rjust(&c, colw)
    );
    // NOTE: Claude Code strips a row's leading whitespace, NBSP included, so a row
    // whose first cell is empty would lose that cell's width and its gutters would
    // slide left. A braille blank (U+2800) draws as a space but isn't whitespace.
    let row = match row.strip_prefix(' ') {
        Some(rest) => format!("\u{2800}{rest}"),
        None => row,
    };
    row.trim_end().to_string()
}

fn count_dirs(p: &Path) -> i64 {
    fs::read_dir(p).map_or(0, |rd| {
        rd.flatten().filter(|e| e.path().is_dir()).count() as i64
    })
}

// files under p, like os.walk: a symlinked dir is neither walked nor counted
fn count_files(p: &Path) -> i64 {
    let Ok(rd) = fs::read_dir(p) else { return 0 };
    let mut n = 0;
    for e in rd.flatten() {
        let path = e.path();
        if path.is_dir() {
            if e.file_type().is_ok_and(|t| t.is_dir()) {
                n += count_files(&path);
            }
        } else {
            n += 1;
        }
    }
    n
}

// projects/*/*/workflows/wf_*.json
fn workflow_count(projects: &Path) -> i64 {
    let visible = |rd: fs::ReadDir| {
        rd.flatten()
            .filter(|e| !e.file_name().to_string_lossy().starts_with('.'))
            .collect::<Vec<_>>()
    };
    let mut n = 0;
    for p in fs::read_dir(projects).map(visible).unwrap_or_default() {
        for s in fs::read_dir(p.path()).map(visible).unwrap_or_default() {
            n += fs::read_dir(s.path().join("workflows")).map_or(0, |rd| {
                rd.flatten()
                    .filter(|e| {
                        let f = e.file_name().to_string_lossy().into_owned();
                        f.starts_with("wf_") && f.ends_with(".json")
                    })
                    .count() as i64
            });
        }
    }
    n
}

fn hook_entries(cfg: &Value) -> i64 {
    let Some(hooks) = at(cfg, &["hooks"]).and_then(Value::as_object) else {
        return 0;
    };
    hooks
        .values()
        .filter_map(Value::as_array)
        .flatten()
        .filter_map(Value::as_object)
        .map(|m| match m.get("hooks") {
            Some(Value::Array(a)) => a.len() as i64,
            Some(Value::Object(o)) => o.len() as i64,
            _ => 0,
        })
        .sum()
}

fn main() {
    let now = std::env::var("SL_NOW") // pins the clock for evals
        .ok()
        .and_then(|v| v.parse::<f64>().ok())
        .unwrap_or_else(|| epoch(SystemTime::now()));
    let home = std::env::var("HOME").unwrap_or_default();
    let claude = PathBuf::from(&home).join(".claude");

    let mut input = String::new();
    let _ = std::io::stdin().read_to_string(&mut input);
    let data: Value = serde_json::from_str(&input).unwrap_or(Value::Null);

    let cwd = match s_at(&data, &["cwd"]) {
        "" => s_at(&data, &["workspace", "current_dir"]),
        c => c,
    }
    .to_string();
    let sid = s_at(&data, &["session_id"]);
    let sid_ok = !sid.is_empty()
        && sid
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-');
    let sid = if sid_ok {
        sid.to_string()
    } else {
        String::new()
    };
    let transcript = s_at(&data, &["transcript_path"]).to_string();

    let env_cols: usize = std::env::var("COLUMNS")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(0);
    let (mut cols, mut cols_src) = if env_cols > 0 {
        (env_cols, "env")
    } else {
        (tty_cols(), "tty")
    };
    if cols == 0 {
        (cols, cols_src) = (120, "default");
    }
    let avail = cols.saturating_sub(4).max(20); // Claude Code cuts a line that comes within ~4 cols of the edge

    let mut top: Option<String> = None;
    let (mut dir_s, mut wt, mut br) = (cwd.clone(), String::new(), String::new());
    if let Some(g) = git_info(&cwd) {
        br = g.branch;
        if realpath(&g.gitdir) != realpath(&g.common) {
            // a linked worktree: show the main repo's path in DIR so the slug isn't printed twice
            wt = basename(&g.top).to_string();
            dir_s = format!(
                "{}{}",
                dirname(&realpath(&g.common)),
                cwd.get(g.top.len()..).unwrap_or("")
            );
        }
        top = Some(g.top);
    }
    for h in [home.clone(), realpath(&home)] {
        // the worktree path above went through realpath
        if h.is_empty() {
            continue;
        }
        if dir_s == h || dir_s.starts_with(&format!("{h}/")) {
            dir_s = format!("~{}", &dir_s[h.len()..]);
            break;
        }
    }

    let used_tokens = [
        at(&data, &["context_window", "current_usage", "input_tokens"]),
        at(&data, &["context_window", "total_input_tokens"]),
    ]
    .into_iter()
    .find(|v| truthy(*v))
    .flatten()
    .and_then(Value::as_f64)
    .unwrap_or(0.0);
    let ctx_size = f_at(&data, &["context_window", "context_window_size"]).unwrap_or(0.0);
    let pct = match f_at(&data, &["context_window", "used_percentage"]) {
        Some(p) => Some(p.round_ties_even() as i64),
        None if ctx_size != 0.0 => Some((used_tokens / ctx_size * 100.0 + 0.5) as i64),
        None => None,
    };

    // iTerm tab title: "[●] repo · NN%" (attention flag set by a hook)
    if std::env::var("TERM_PROGRAM").as_deref() == Ok("iTerm.app") {
        let tdir = claude.join(".title-state");
        let _ = fs::create_dir_all(&tdir);
        let key = if sid.is_empty() { "nosess" } else { &sid };
        let p = pct.unwrap_or(0);
        let _ = fs::write(tdir.join(format!("{key}.pct")), format!("{p}\n"));
        let mark = if tdir.join(key).exists() { "● " } else { "" };
        let name = clean(basename(top.as_deref().unwrap_or(&cwd)));
        let name = if name.is_empty() {
            "claude".to_string()
        } else {
            name
        };
        if let Ok(mut tty) = fs::OpenOptions::new().write(true).open("/dev/tty") {
            let _ = write!(tty, "\x1b]0;{mark}{name} · {p}%\x07");
        }
    }

    let mut ctx = Ctx {
        now,
        cache: claude.join(".cache"),
        claude,
        data,
        project: top.clone().unwrap_or_else(|| cwd.clone()),
        cwd,
        sid,
        transcript,
        pct,
        scan: Map::new(),
    };
    ctx.scan_transcript();

    let dir_cell = |limit: usize| {
        // a long path loses its start, not its end: the repo name is what you read
        let d = clean(&dir_s);
        let d = if d.is_empty() { "?".to_string() } else { d };
        let room = limit.saturating_sub(5);
        let n = d.chars().count();
        let d = if n > room {
            format!(
                "…{}",
                d.chars().skip(n + 1 - room.max(1)).collect::<String>()
            )
        } else {
            d
        };
        format!("{CYAN}DIR:{R} {WHITE}{d}{R}")
    };
    let branch_cell = || {
        // a worktree is nearly always on the branch it was named for, so WT shows
        // only when the two differ (detached HEAD, or another branch checked out)
        if br.is_empty() {
            return String::new();
        }
        let s = format!("{YELLOW}⎇ {}{R}", clean(&br));
        if !wt.is_empty() && wt != br && wt != br.replace('/', "-") {
            return format!("{CYAN}WT:{R} {MAGENTA}{}{R}{SEP}{s}", clean(&wt));
        }
        s
    };

    // ── layout: a fixed 3x3 grid, cells numbered 1-9 left to right ──
    //   1 model+effort | 2 usage    | 3 speed
    //   4 memory       | 5 learning | 6 context
    //   7 busy         | 8 files    | 9 cc/sk/wf/hk
    // Columns are equal width and the third is right-justified. Below MIN_COL a
    // column the grid stops being readable, so the cells stack in 1-9 order instead.
    let colw = (avail - 6) / 3;
    let grid_mode = colw >= MIN_COL;
    let bar_w = if grid_mode {
        (colw as i64 - 14).max(10)
    } else {
        30
    };
    let model = ctx.model_cell();
    let usec = ctx.use_cell();
    let speed = ctx.speed_cell();
    let mem = Some(ctx.mem_cell());
    let learn = ctx.learning_cell();
    let cctx = ctx.context_cell(bar_w);
    let cc = Some(ctx.cc_cell());
    let files = ctx.files_cell();
    let act = Some(ctx.activity_cell());
    let grid = [[model, usec, speed], [mem, learn, cctx], [act, files, cc]];

    let row3 = |cells: [String; 3]| grid_row(cells, colw);
    let mut out: Vec<String> = Vec::new();
    if grid_mode {
        // top row: DIR spans cells 1+2, the branch sits right-justified in cell 3
        let span = 2 * colw + width(GUTTER);
        let b = truncate(&branch_cell(), colw);
        out.push(if b.is_empty() {
            dir_cell(span)
        } else {
            format!("{}{GUTTER}{}", pad(&dir_cell(span), span), rjust(&b, colw))
        });
        for row in &grid {
            let cells = row
                .clone()
                .map(|c| truncate(c.as_deref().unwrap_or(""), colw));
            if cells.iter().all(String::is_empty) {
                continue;
            }
            out.push(row3(cells));
        }
    } else {
        out.push(dir_cell(avail));
        if !br.is_empty() {
            out.push(truncate(&branch_cell(), avail));
        }
        out.extend(
            grid.iter()
                .flatten()
                .flatten()
                .filter(|c| !c.is_empty())
                .map(|c| truncate(c, avail)),
        );
    }

    // sub-agents, below the grid on the same gutters, 3 a row; nothing when there are none
    let mut agents = ctx.agent_cells();
    if agents.len() > AGENT_MAX {
        let more = agents.len() - AGENT_MAX + 1;
        agents.truncate(AGENT_MAX - 1);
        agents.push(format!("{DIM}+{more} more{R}"));
    }
    if grid_mode {
        for chunk in agents.chunks(3) {
            let get = |i: usize| chunk.get(i).map_or(String::new(), |a| truncate(a, colw));
            out.push(row3([get(0), get(1), get(2)]));
        }
    } else {
        out.extend(agents.iter().map(|a| truncate(a, avail)));
    }
    ctx.save_scan();

    // the last payload, for checking what Claude Code actually sends; _statusline
    // says where the width came from, so a stacked layout can be traced
    let mut dump = match ctx.data {
        Value::Object(m) => m,
        _ => Map::new(),
    };
    dump.insert(
        "_statusline".into(),
        json!({"cols": cols, "cols_src": cols_src, "env_COLUMNS": env_cols}),
    );
    let _ = fs::write(
        ctx.cache.join("statusline_last_input.json"),
        Value::Object(dump).to_string(),
    );

    let mut stdout = std::io::stdout().lock();
    let _ = writeln!(stdout, "{}", out.join("\n"));
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A worktree's commondir is relative ("../.."); DIR shows the main repo only if it resolves.
    #[test]
    fn normpath_resolves_relative_commondir() {
        assert_eq!(
            normpath(&join("/r/.git/worktrees/feat", "../..")),
            "/r/.git"
        );
        assert_eq!(normpath("/a/./b//c/"), "/a/b/c");
    }

    /// Payload keys missing, null or the wrong type read as absent, never a panic.
    #[test]
    fn at_tolerates_wrong_shapes() {
        let v = json!({"a": {"b": 1}, "c": [1]});
        assert_eq!(f_at(&v, &["a", "b"]), Some(1.0));
        assert!(at(&v, &["c", "x"]).is_none());
        assert!(at(&Value::Null, &["a"]).is_none());
    }

    #[test]
    fn hook_entries_counts_each_command() {
        let cfg = json!({"hooks": {"Stop": [{"hooks": [1, 2]}, {"hooks": [3]}], "X": "bad"}});
        assert_eq!(hook_entries(&cfg), 3);
    }

    // Display columns of each gutter in a row as Claude Code draws it. It strips a
    // row's leading whitespace (anthropics/claude-code #69598, #29206); trim_start
    // drops every Unicode White_Space char as JS trim does, NBSP included.
    fn gutter_cols(row: &str) -> Vec<usize> {
        let row = row.trim_start();
        row.match_indices('┃')
            .map(|(i, _)| width(row.get(..i).unwrap_or("")))
            .collect()
    }

    /// An empty first cell (model not loaded yet, a feature not installed) must
    /// still take its width, or that row's gutters land left of every other row's.
    #[test]
    fn empty_first_cell_keeps_gutter_columns() {
        let s = |t: &str| t.to_string();
        let full = gutter_cols(&grid_row([s("model"), s("use"), s("speed")], 12));
        let empty = gutter_cols(&grid_row([s(""), s("use"), s("speed")], 12));
        assert_eq!(full.len(), 2, "row should have two gutters: {full:?}");
        assert_eq!(empty, full, "gutters moved when cell 1 was empty");
    }

    /// An empty middle cell holds its width too, so cell 3 stays right-justified.
    #[test]
    fn empty_middle_cell_keeps_gutter_columns() {
        let s = |t: &str| t.to_string();
        let full = gutter_cols(&grid_row([s("a"), s("b"), s("c")], 12));
        let empty = gutter_cols(&grid_row([s(""), s(""), s("c")], 12));
        assert_eq!(empty, full, "gutters moved when cells 1 and 2 were empty");
    }
}
