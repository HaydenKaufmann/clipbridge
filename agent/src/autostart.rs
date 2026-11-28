//! Start at login, and start now: a launchd LaunchAgent on macOS, the
//! per-user Run key on Windows, an XDG autostart entry on Linux. None need
//! administrator rights.

#[cfg(target_os = "macos")]
mod imp {
    use std::path::PathBuf;
    use std::process::Command;

    use anyhow::{Context, Result, bail};

    const LABEL: &str = "com.clipbridge.agent";

    fn home() -> Result<PathBuf> {
        std::env::var_os("HOME")
            .map(PathBuf::from)
            .context("HOME is not set")
    }

    fn plist_path() -> Result<PathBuf> {
        Ok(home()?
            .join("Library/LaunchAgents")
            .join(format!("{LABEL}.plist")))
    }

    fn domain() -> Result<String> {
        let out = Command::new("id")
            .arg("-u")
            .output()
            .context("can't run id -u")?;
        Ok(format!(
            "gui/{}",
            String::from_utf8_lossy(&out.stdout).trim()
        ))
    }

    fn xml_escape(s: &str) -> String {
        s.replace('&', "&amp;")
            .replace('<', "&lt;")
            .replace('>', "&gt;")
    }

    pub fn install() -> Result<()> {
        let exe = std::env::current_exe()?.canonicalize()?;
        let exe = exe.to_str().context("executable path isn't valid UTF-8")?;
        if exe.contains("/target/") {
            println!(
                "Note: installing from a cargo build folder. If you rebuild or delete it, \
                 login start breaks. `cargo install --path agent` puts a stable copy in ~/.cargo/bin."
            );
        }
        let log = home()?.join("Library/Logs/clipbridge-agent.log");
        let log = log.to_str().context("log path isn't valid UTF-8")?;

        let plist = format!(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>{LABEL}</string>
    <key>ProgramArguments</key>
    <array><string>{exe}</string><string>run</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><true/>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardOutPath</key><string>{log}</string>
    <key>StandardErrorPath</key><string>{log}</string>
</dict>
</plist>
"#,
            exe = xml_escape(exe),
            log = xml_escape(log),
        );

        let path = plist_path()?;
        std::fs::create_dir_all(path.parent().unwrap())?;
        // Replace any older install so the new path takes effect. bootout returns before
        // the old agent has stopped, and bootstrapping meanwhile fails (error 5), so wait
        // for it to go, then retry briefly.
        let service = format!("{}/{LABEL}", domain()?);
        let _ = Command::new("launchctl")
            .args(["bootout", &service])
            .output();
        for _ in 0..50 {
            let loaded = Command::new("launchctl")
                .args(["print", &service])
                .output()
                .is_ok_and(|o| o.status.success());
            if !loaded {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
        std::fs::write(&path, plist)?;

        let mut last = None;
        for _ in 0..5 {
            let out = Command::new("launchctl")
                .args(["bootstrap", &domain()?, path.to_str().unwrap()])
                .output()?;
            if out.status.success() {
                last = None;
                break;
            }
            last = Some(String::from_utf8_lossy(&out.stderr).trim().to_string());
            std::thread::sleep(std::time::Duration::from_millis(500));
        }
        if let Some(err) = last {
            bail!("launchctl bootstrap failed: {err}");
        }
        println!("Installed: the agent now runs at login and is running now.");
        println!("Log: {log}");
        Ok(())
    }

    pub fn uninstall() -> Result<()> {
        let path = plist_path()?;
        let _ = Command::new("launchctl")
            .args(["bootout", &format!("{}/{LABEL}", domain()?)])
            .output();
        if path.exists() {
            std::fs::remove_file(&path)?;
            println!("Uninstalled: the agent is stopped and won't start at login.");
        } else {
            println!("The agent wasn't installed.");
        }
        Ok(())
    }
}

#[cfg(target_os = "macos")]
pub use imp::{install, uninstall};

/// Starts `exe run` in the background, detached from this process.
#[cfg(not(target_os = "macos"))]
fn start_now(exe: &std::path::Path) -> anyhow::Result<()> {
    use std::process::{Command, Stdio};
    let mut cmd = Command::new(exe);
    cmd.arg("run")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const DETACHED_PROCESS: u32 = 0x0000_0008;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(DETACHED_PROCESS | CREATE_NO_WINDOW);
    }
    cmd.spawn()?;
    Ok(())
}

#[cfg(windows)]
mod imp {
    use std::process::Command;

    use anyhow::{Context, Result, bail};

    const KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
    const VALUE: &str = "ClipBridgeAgent";

    pub fn install() -> Result<()> {
        let exe = std::env::current_exe()?;
        let path = exe
            .to_str()
            .context("executable path isn't valid Unicode")?;
        let status = Command::new("reg")
            .args(["add", KEY, "/v", VALUE, "/t", "REG_SZ", "/d"])
            .arg(format!("\"{path}\" run"))
            .arg("/f")
            .status()
            .context("can't run reg")?;
        if !status.success() {
            bail!("reg add failed ({status})");
        }
        super::start_now(&exe)?;
        println!("Installed: the agent now runs at login and is running now.");
        Ok(())
    }

    pub fn uninstall() -> Result<()> {
        let removed = Command::new("reg")
            .args(["delete", KEY, "/v", VALUE, "/f"])
            .output()
            .map(|o| o.status.success())
            .unwrap_or(false);
        // Stop a running copy (other than this one).
        let _ = Command::new("taskkill")
            .args(["/IM", "clipbridge-agent.exe", "/FI"])
            .arg(format!("PID ne {}", std::process::id()))
            .output();
        println!(
            "{}",
            if removed {
                "Uninstalled: the agent is stopped and won't start at login."
            } else {
                "The agent wasn't installed."
            }
        );
        Ok(())
    }
}

#[cfg(all(unix, not(target_os = "macos")))]
mod imp {
    use std::path::PathBuf;
    use std::process::Command;

    use anyhow::{Context, Result};

    fn entry() -> Result<PathBuf> {
        let config = std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
            .context("neither XDG_CONFIG_HOME nor HOME is set")?;
        Ok(config.join("autostart/clipbridge-agent.desktop"))
    }

    pub fn install() -> Result<()> {
        let exe = std::env::current_exe()?.canonicalize()?;
        let path = exe.to_str().context("executable path isn't valid UTF-8")?;
        // An autostart entry runs inside the desktop session, so the agent can
        // reach the clipboard (a systemd service often can't).
        let desktop = format!(
            "[Desktop Entry]\nType=Application\nName=ClipBridge agent\n\
             Comment=Sets this computer's clipboard from the ClipBridge dongle\n\
             Exec=\"{path}\" run\nTerminal=false\nX-GNOME-Autostart-enabled=true\n"
        );
        let file = entry()?;
        std::fs::create_dir_all(file.parent().unwrap())?;
        std::fs::write(&file, desktop)?;
        super::start_now(&exe)?;
        println!("Installed: the agent now runs at login and is running now.");
        println!("Login entry: {}", file.display());
        if !serial_access() {
            println!(
                "Note: your user can't open serial ports yet. Run\n  \
                 sudo usermod -aG dialout $USER\nthen log out and back in."
            );
        }
        Ok(())
    }

    /// Whether this user is in a group that can open USB serial ports.
    fn serial_access() -> bool {
        Command::new("id")
            .arg("-nG")
            .output()
            .map(|o| {
                let groups = String::from_utf8_lossy(&o.stdout);
                groups
                    .split_whitespace()
                    .any(|g| g == "dialout" || g == "uucp")
            })
            .unwrap_or(true)
    }

    pub fn uninstall() -> Result<()> {
        let file = entry()?;
        let _ = Command::new("pkill")
            .args(["-f", "clipbridge-agent run"])
            .output();
        if file.exists() {
            std::fs::remove_file(&file)?;
            println!("Uninstalled: the agent is stopped and won't start at login.");
        } else {
            println!("The agent wasn't installed.");
        }
        Ok(())
    }
}

#[cfg(not(target_os = "macos"))]
pub use imp::{install, uninstall};
