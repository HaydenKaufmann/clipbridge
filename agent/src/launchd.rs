//! Start-at-login support via a launchd LaunchAgent (macOS only for now).

#[cfg(not(target_os = "macos"))]
use anyhow::Result;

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
        // Replace any older install so the new path takes effect.
        let _ = Command::new("launchctl")
            .args(["bootout", &format!("{}/{LABEL}", domain()?)])
            .output();
        std::fs::write(&path, plist)?;

        let status = Command::new("launchctl")
            .args(["bootstrap", &domain()?, path.to_str().unwrap()])
            .status()?;
        if !status.success() {
            bail!("launchctl bootstrap failed ({status})");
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

#[cfg(not(target_os = "macos"))]
pub fn install() -> Result<()> {
    anyhow::bail!("start-at-login isn't supported on this OS yet; run `clipbridge-agent` directly")
}

#[cfg(not(target_os = "macos"))]
pub fn uninstall() -> Result<()> {
    install()
}
