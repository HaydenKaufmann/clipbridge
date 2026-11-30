//! Shows the dongle's pairing code in a small window, so the user can compare it
//! with the phone without clicking into a text field first. Uses what each OS
//! already has: osascript on macOS, PowerShell on Windows, zenity or notify-send
//! on Linux. Best effort: if none works, the dongle's code is still in the log.

use std::process::{Child, Command};

/// The code as the phone shows it: "123 456".
pub fn spaced(code: &str) -> String {
    if code.len() == 6 && code.bytes().all(|b| b.is_ascii_digit()) {
        format!("{} {}", &code[..3], &code[3..])
    } else {
        code.to_string()
    }
}

pub fn message(code: &str) -> String {
    format!(
        "ClipBridge pairing code\n\n{}\n\nIf your phone shows the same code, press BOOT once on the dongle.",
        spaced(code)
    )
}

/// The open code window, closed when pairing ends or a new code arrives.
#[derive(Default)]
pub struct PairPopup {
    child: Option<Child>,
}

impl PairPopup {
    pub fn show(&mut self, code: &str) {
        self.close();
        match spawn(&message(code)) {
            Ok(child) => self.child = Some(child),
            Err(e) => println!("Couldn't show the pairing code window ({e:#})"),
        }
    }

    pub fn close(&mut self) {
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

impl Drop for PairPopup {
    fn drop(&mut self) {
        self.close();
    }
}

#[cfg(target_os = "macos")]
fn spawn(text: &str) -> std::io::Result<Child> {
    let quoted = text.replace('\\', "\\\\").replace('"', "\\\"");
    Command::new("osascript")
        .arg("-e")
        .arg("activate")
        .arg("-e")
        .arg(format!(
            "display dialog \"{quoted}\" with title \"ClipBridge\" buttons {{\"OK\"}} \
             default button 1 giving up after 120"
        ))
        .spawn()
}

#[cfg(windows)]
fn spawn(text: &str) -> std::io::Result<Child> {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let quoted = text.replace('\'', "''").replace('\n', "`n");
    Command::new("powershell")
        .args(["-NoProfile", "-NonInteractive", "-Command"])
        .arg(format!(
            "Add-Type -AssemblyName PresentationFramework; \
             [System.Windows.MessageBox]::Show(\"{quoted}\", 'ClipBridge') | Out-Null"
        ))
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
}

#[cfg(not(any(target_os = "macos", windows)))]
fn spawn(text: &str) -> std::io::Result<Child> {
    Command::new("zenity")
        .args(["--info", "--title=ClipBridge", "--timeout=120"])
        .arg(format!("--text={text}"))
        .spawn()
        .or_else(|_| {
            Command::new("notify-send")
                .args(["-t", "120000", "ClipBridge"])
                .arg(text)
                .spawn()
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spaces_codes_like_the_phone() {
        assert_eq!(spaced("012345"), "012 345");
        assert_eq!(spaced("12345"), "12345");
        assert!(message("123456").contains("123 456"));
    }
}
