//! Runs commands for the paired phone (docs/app-commands.md).
//!
//! Off until turned on at this computer with `clipbridge-agent shell enable`.
//! The phone starts a command as a job and polls its output; every request is
//! answered at once, so it fits the dongle's 3 s request/reply path.

use std::collections::HashMap;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

/// Output a job keeps; older output is dropped from the front.
pub const KEEP: usize = 2 * 1024 * 1024;
/// Most output in one read reply.
pub const READ_MAX: usize = 32 * 1024;
/// Longest reply JSON: under the dongle's 64 KB relay limit (CB_REPLY_MAX).
pub const REPLY_LIMIT: usize = 60 * 1024;
/// Jobs running at once.
pub const MAX_RUNNING: usize = 4;
const DEFAULT_TIMEOUT: u64 = 300;
const MAX_TIMEOUT: u64 = 3600;
/// How long a finished job is kept for the phone to read.
const FORGET_AFTER: Duration = Duration::from_secs(600);

/// Whether the shell is on, and where commands may start.
#[derive(Debug, Default, Clone, Serialize, Deserialize, PartialEq)]
pub struct Config {
    pub enabled: bool,
    #[serde(default)]
    pub folders: Vec<PathBuf>,
}

impl Config {
    pub fn path() -> Result<PathBuf> {
        let base = if cfg!(windows) {
            std::env::var_os("APPDATA").map(PathBuf::from)
        } else if cfg!(target_os = "macos") {
            home().map(|h| h.join("Library/Application Support"))
        } else {
            std::env::var_os("XDG_CONFIG_HOME")
                .map(PathBuf::from)
                .or_else(|| home().map(|h| h.join(".config")))
        };
        Ok(base
            .context("can't find the settings folder")?
            .join("clipbridge")
            .join("agent.json"))
    }

    /// The saved settings; off if there are none.
    pub fn load() -> Config {
        Self::path()
            .ok()
            .and_then(|p| std::fs::read_to_string(p).ok())
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default()
    }

    pub fn save(&self) -> Result<()> {
        let path = Self::path()?;
        std::fs::create_dir_all(path.parent().unwrap())?;
        std::fs::write(&path, serde_json::to_string_pretty(self)?)
            .with_context(|| format!("can't write {}", path.display()))
    }

    /// The allowed folders, or the home folder if none are listed.
    fn roots(&self) -> Vec<PathBuf> {
        if self.folders.is_empty() {
            home().into_iter().collect()
        } else {
            self.folders.clone()
        }
    }

    /// Where a command asked to start in [cwd] may run, or None if that's
    /// outside the allowed folders.
    pub fn resolve_cwd(&self, cwd: Option<&str>) -> Option<PathBuf> {
        let roots: Vec<PathBuf> = self
            .roots()
            .iter()
            .filter_map(|r| r.canonicalize().ok())
            .collect();
        let wanted = match cwd {
            None | Some("") => return roots.first().cloned(),
            Some(c) => expand(c),
        };
        let wanted = wanted.canonicalize().ok()?;
        roots
            .iter()
            .any(|r| wanted.starts_with(r))
            .then_some(wanted)
    }
}

fn home() -> Option<PathBuf> {
    std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).map(PathBuf::from)
}

/// `~/x` → the home folder's `x`.
fn expand(path: &str) -> PathBuf {
    match (path.strip_prefix("~/").or(path.strip_prefix("~\\")), home()) {
        (Some(rest), Some(h)) => h.join(rest),
        _ if path == "~" => home().unwrap_or_else(|| PathBuf::from(path)),
        _ => PathBuf::from(path),
    }
}

/// The shell commands run through, and its name for the phone.
pub fn shell_program() -> (String, Vec<&'static str>) {
    if cfg!(windows) {
        (
            "powershell".into(),
            vec!["-NoLogo", "-NoProfile", "-NonInteractive", "-Command"],
        )
    } else {
        let sh = std::env::var("SHELL")
            .ok()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| {
                if cfg!(target_os = "macos") {
                    "/bin/zsh".into()
                } else {
                    "/bin/bash".into()
                }
            });
        // A login shell, so PATH is what the user sees in a terminal.
        (sh, vec!["-lc"])
    }
}

/// One command's output and state.
#[derive(Default)]
struct Job {
    /// Output kept, and how many bytes were dropped before it.
    out: Vec<u8>,
    dropped: usize,
    done: bool,
    exit: Option<i32>,
    started: Option<Instant>,
    finished: Option<Instant>,
    stop: bool,
    timed_out: bool,
}

impl Job {
    fn push(&mut self, bytes: &[u8]) {
        self.out.extend_from_slice(bytes);
        if self.out.len() > KEEP {
            let cut = self.out.len() - KEEP;
            self.out.drain(..cut);
            self.dropped += cut;
        }
    }
}

/// The jobs this agent is running or has just run.
#[derive(Default)]
pub struct Jobs {
    jobs: HashMap<String, Arc<Mutex<Job>>>,
    next: u32,
}

#[derive(Deserialize)]
struct Request {
    op: String,
    cmd: Option<String>,
    cwd: Option<String>,
    timeout: Option<u64>,
    job: Option<String>,
    from: Option<usize>,
}

fn error(code: &str, message: &str) -> Value {
    json!({"ok": false, "error": code, "message": message})
}

impl Jobs {
    /// Answers one request from the phone (a JSON object) with a JSON reply.
    pub fn handle(&mut self, config: &Config, request: &[u8]) -> String {
        self.forget_old();
        let reply = match serde_json::from_slice::<Request>(request) {
            Err(e) => error("bad-request", &e.to_string()),
            Ok(r) => self.answer(config, r),
        };
        reply.to_string()
    }

    fn answer(&mut self, config: &Config, r: Request) -> Value {
        if r.op == "status" {
            let (sh, _) = shell_program();
            return json!({
                "ok": true,
                "shell": config.enabled,
                "os": std::env::consts::OS,
                "shellPath": sh,
                "folders": config.roots(),
            });
        }
        if !config.enabled {
            return error(
                "shell-off",
                "The shell is off on this computer. Run `clipbridge-agent shell enable` there.",
            );
        }
        match r.op.as_str() {
            "start" => {
                let Some(cmd) = r.cmd.filter(|c| !c.trim().is_empty()) else {
                    return error("bad-request", "no command");
                };
                let Some(cwd) = config.resolve_cwd(r.cwd.as_deref()) else {
                    return error("folder", "That folder isn't one the shell may use.");
                };
                let running = self
                    .jobs
                    .values()
                    .filter(|j| !j.lock().unwrap().done)
                    .count();
                if running >= MAX_RUNNING {
                    return error("busy", "Too many commands are running.");
                }
                let timeout = r.timeout.unwrap_or(DEFAULT_TIMEOUT).clamp(1, MAX_TIMEOUT);
                match spawn(&cmd, &cwd, Duration::from_secs(timeout)) {
                    Ok(job) => {
                        self.next += 1;
                        let id = format!("j{}", self.next);
                        // Shown on this computer, so you can see what your phone ran.
                        println!("Your phone ran (in {}): {cmd}", cwd.display());
                        self.jobs.insert(id.clone(), job);
                        json!({"ok": true, "job": id})
                    }
                    Err(e) => error("start-failed", &format!("{e:#}")),
                }
            }
            "read" => {
                let Some(job) = r.job.as_deref().and_then(|id| self.jobs.get(id)) else {
                    return error(
                        "no-job",
                        "No such command (finished ones go after 10 minutes).",
                    );
                };
                read(&job.lock().unwrap(), r.from.unwrap_or(0))
            }
            "stop" => {
                let Some(job) = r.job.as_deref().and_then(|id| self.jobs.get(id)) else {
                    return error("no-job", "No such command.");
                };
                job.lock().unwrap().stop = true;
                json!({"ok": true})
            }
            other => error("bad-request", &format!("unknown op {other}")),
        }
    }

    fn forget_old(&mut self) {
        self.jobs.retain(|_, j| {
            let j = j.lock().unwrap();
            !j.finished.is_some_and(|f| f.elapsed() > FORGET_AFTER)
        });
    }
}

fn read(job: &Job, from: usize) -> Value {
    let start = (from.max(job.dropped) - job.dropped).min(job.out.len());
    let mut len = READ_MAX;
    loop {
        let reply = read_piece(job, from, start, len);
        // Escaped control characters (colours) can make the JSON much longer than the
        // output; keep it within what the dongle relays.
        if len <= 256 || reply.to_string().len() <= REPLY_LIMIT {
            return reply;
        }
        len /= 2;
    }
}

fn read_piece(job: &Job, from: usize, start: usize, len: usize) -> Value {
    let skipped = job.dropped.saturating_sub(from);
    let mut end = (start + len).min(job.out.len());
    // Don't split a UTF-8 character across two reads.
    while end > start && end < job.out.len() && (job.out[end] & 0xC0) == 0x80 {
        end -= 1;
    }
    let all_read = end == job.out.len();
    let secs = match (job.started, job.finished) {
        (Some(s), Some(f)) => f.duration_since(s).as_secs_f64(),
        (Some(s), None) => s.elapsed().as_secs_f64(),
        _ => 0.0,
    };
    let mut reply = json!({
        "ok": true,
        "out": String::from_utf8_lossy(&job.out[start..end]),
        "next": job.dropped + end,
        // Done only once the phone has read everything.
        "done": job.done && all_read,
        "exit": if job.done && all_read { json!(job.exit) } else { Value::Null },
        "secs": (secs * 10.0).round() / 10.0,
    });
    if skipped > 0 {
        reply["skipped"] = json!(skipped);
    }
    if job.timed_out && job.done && all_read {
        reply["timedOut"] = json!(true);
    }
    reply
}

fn spawn(cmd: &str, cwd: &Path, timeout: Duration) -> Result<Arc<Mutex<Job>>> {
    let (sh, args) = shell_program();
    let mut child = Command::new(&sh)
        .args(args)
        .arg(cmd)
        .current_dir(cwd)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .with_context(|| format!("can't start {sh}"))?;
    let job = Arc::new(Mutex::new(Job {
        started: Some(Instant::now()),
        ..Job::default()
    }));
    let mut readers = Vec::new();
    for stream in [
        child
            .stdout
            .take()
            .map(|s| Box::new(s) as Box<dyn Read + Send>),
        child
            .stderr
            .take()
            .map(|s| Box::new(s) as Box<dyn Read + Send>),
    ]
    .into_iter()
    .flatten()
    {
        let job = job.clone();
        readers.push(thread::spawn(move || pump(stream, &job)));
    }
    let watched = job.clone();
    thread::spawn(move || watch(child, &watched, timeout, readers));
    Ok(job)
}

fn pump(mut stream: Box<dyn Read + Send>, job: &Mutex<Job>) {
    let mut buf = [0u8; 8192];
    while let Ok(n) = stream.read(&mut buf) {
        if n == 0 {
            break;
        }
        job.lock().unwrap().push(&buf[..n]);
    }
}

/// Waits for the command, killing it when asked to or when it runs too long.
fn watch(
    mut child: Child,
    job: &Mutex<Job>,
    timeout: Duration,
    readers: Vec<thread::JoinHandle<()>>,
) {
    let started = Instant::now();
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break Some(status),
            Ok(None) => {}
            Err(_) => break None,
        }
        let (stop, late) = (job.lock().unwrap().stop, started.elapsed() > timeout);
        if stop || late {
            let _ = child.kill();
            job.lock().unwrap().timed_out = late;
            break child.wait().ok();
        }
        thread::sleep(Duration::from_millis(50));
    };
    for r in readers {
        let _ = r.join();
    }
    let mut j = job.lock().unwrap();
    j.exit = status.and_then(|s| s.code());
    j.done = true;
    j.finished = Some(Instant::now());
}

#[cfg(test)]
mod tests {
    use super::*;

    fn on() -> Config {
        Config {
            enabled: true,
            folders: vec![std::env::temp_dir()],
        }
    }

    fn ask(jobs: &mut Jobs, config: &Config, request: Value) -> Value {
        serde_json::from_str(&jobs.handle(config, request.to_string().as_bytes())).unwrap()
    }

    /// Polls a job until it's done, gathering its output. Only the Unix
    /// tests run real commands, so it's Unix-only too.
    #[cfg(unix)]
    fn finish(jobs: &mut Jobs, config: &Config, id: &str) -> (String, Value) {
        let mut out = String::new();
        let mut from = 0;
        for _ in 0..200 {
            let r = ask(jobs, config, json!({"op": "read", "job": id, "from": from}));
            out += r["out"].as_str().unwrap();
            from = r["next"].as_u64().unwrap() as usize;
            if r["done"] == true {
                return (out, r);
            }
            thread::sleep(Duration::from_millis(25));
        }
        panic!("job didn't finish");
    }

    #[test]
    fn off_until_enabled() {
        let mut jobs = Jobs::default();
        let r = ask(
            &mut jobs,
            &Config::default(),
            json!({"op": "start", "cmd": "echo hi"}),
        );
        assert_eq!(r["error"], "shell-off");
        let s = ask(&mut jobs, &Config::default(), json!({"op": "status"}));
        assert_eq!(
            (s["ok"].clone(), s["shell"].clone()),
            (json!(true), json!(false))
        );
    }

    #[cfg(unix)]
    #[test]
    fn runs_a_command_and_reads_its_output_and_exit_code() {
        let (mut jobs, config) = (Jobs::default(), on());
        let r = ask(
            &mut jobs,
            &config,
            json!({"op": "start", "cmd": "echo hello; echo oops >&2; exit 3"}),
        );
        let id = r["job"].as_str().unwrap().to_string();
        let (out, last) = finish(&mut jobs, &config, &id);
        assert!(out.contains("hello") && out.contains("oops"), "{out}");
        assert_eq!(last["exit"], 3);
    }

    #[cfg(unix)]
    #[test]
    fn long_output_comes_in_pieces() {
        let (mut jobs, config) = (Jobs::default(), on());
        let r = ask(
            &mut jobs,
            &config,
            json!({"op": "start", "cmd": "head -c 100000 /dev/zero | tr '\\0' x"}),
        );
        let id = r["job"].as_str().unwrap().to_string();
        let (out, last) = finish(&mut jobs, &config, &id);
        assert_eq!(out.len(), 100_000);
        assert_eq!(last["exit"], 0);
    }

    #[cfg(unix)]
    #[test]
    fn stop_and_timeout_kill_it() {
        let (mut jobs, config) = (Jobs::default(), on());
        let r = ask(
            &mut jobs,
            &config,
            json!({"op": "start", "cmd": "sleep 30"}),
        );
        let id = r["job"].as_str().unwrap().to_string();
        assert_eq!(
            ask(&mut jobs, &config, json!({"op": "stop", "job": id}))["ok"],
            true
        );
        let (_, last) = finish(&mut jobs, &config, &id);
        assert_eq!(last["done"], true);

        let r = ask(
            &mut jobs,
            &config,
            json!({"op": "start", "cmd": "sleep 30", "timeout": 1}),
        );
        let id = r["job"].as_str().unwrap().to_string();
        let (_, last) = finish(&mut jobs, &config, &id);
        assert_eq!(last["timedOut"], true);
    }

    #[test]
    fn refuses_folders_outside_the_allowed_ones() {
        let config = on();
        assert!(config.resolve_cwd(None).is_some());
        assert!(
            config
                .resolve_cwd(Some(std::env::temp_dir().to_str().unwrap()))
                .is_some()
        );
        let outside = if cfg!(windows) { "C:\\Windows" } else { "/usr" };
        assert_eq!(config.resolve_cwd(Some(outside)), None);
        let mut jobs = Jobs::default();
        let r = ask(
            &mut jobs,
            &config,
            json!({"op": "start", "cmd": "ls", "cwd": outside}),
        );
        assert_eq!(r["error"], "folder");
    }

    #[test]
    fn reading_drops_nothing_silently() {
        let mut job = Job::default();
        job.push(&vec![b'a'; KEEP]);
        job.push(b"tail");
        let r = read(&job, 0);
        assert_eq!(r["skipped"], 4);
        assert_eq!(r["out"].as_str().unwrap().len(), READ_MAX);
        let r = read(&job, KEEP + 4 - 4);
        assert_eq!(r["out"], "tail");
    }

    #[test]
    fn replies_stay_under_the_relay_limit() {
        let mut job = Job::default();
        job.push(&vec![0x1b; READ_MAX * 2]); // each becomes \u001b in JSON
        let r = read(&job, 0);
        assert!(r.to_string().len() <= REPLY_LIMIT);
        assert!(r["next"].as_u64().unwrap() > 0, "still makes progress");
    }

    #[test]
    fn bad_requests_get_an_error() {
        let mut jobs = Jobs::default();
        let r: Value = serde_json::from_str(&jobs.handle(&on(), b"not json")).unwrap();
        assert_eq!(r["error"], "bad-request");
        assert_eq!(
            ask(&mut jobs, &on(), json!({"op": "read", "job": "j99"}))["error"],
            "no-job"
        );
    }
}
