//! ClipBridge desktop agent: sets this computer's clipboard from the dongle.
//!
//! While running it says HELLO to the dongle every 2 s, which switches the
//! dongle from typing (HID) to clipboard mode. Stop the agent and the dongle
//! goes back to typing within 5 s.

// No console window when started at login on Windows; a terminal still gets
// output through `attach_console`.
#![cfg_attr(windows, windows_subsystem = "windows")]

mod autostart;
mod pair_popup;
mod protocol;
mod shell;

use std::io::{self, BufRead, BufReader, Write};
use std::net::TcpListener;
use std::thread;
use std::time::{Duration, Instant};

use anyhow::{Context, Result, bail};
use arboard::{Clipboard, ImageData};
use serialport::{SerialPort, SerialPortType};

use protocol::DeviceLine;

const ESPRESSIF_VID: u16 = 0x303a;
const CLIPBRIDGE_PID: u16 = 0x4005;
const HELLO_INTERVAL: Duration = Duration::from_secs(2);
const RETRY_INTERVAL: Duration = Duration::from_secs(1);

/// Held while an agent runs, so a second copy (an installer run twice, a
/// login item plus a terminal) exits instead of fighting over the port.
const INSTANCE_LOCK: &str = "127.0.0.1:47191";

const USAGE: &str = "\
Usage: clipbridge-agent [command] [--verbose]

Commands:
  run         Run in the foreground (default)
  install     Start now and at every login
  uninstall   Stop, and don't start at login
  shell enable [--folder PATH]...
              Let your phone's apps run commands here (in PATH, or your home folder)
  shell disable
              Stop them
  shell status
              Show whether it's on, and where
  version     Print the version

Options:
  --verbose   Also print the dongle's log output";

fn main() -> Result<()> {
    #[cfg(windows)]
    attach_console();
    let args: Vec<String> = std::env::args().skip(1).collect();
    let verbose = args.iter().any(|a| a == "--verbose" || a == "-v");
    let command = args
        .iter()
        .find(|a| !a.starts_with('-'))
        .map(String::as_str);

    match command {
        None | Some("run") => run(verbose),
        Some("install") => autostart::install(),
        Some("shell") => shell_command(&args),
        Some("uninstall") => autostart::uninstall(),
        Some("version") => {
            println!("{}", protocol::identity());
            Ok(())
        }
        Some("help") => {
            println!("{USAGE}");
            Ok(())
        }
        Some(other) => bail!("unknown command '{other}'\n\n{USAGE}"),
    }
}

/// `shell enable|disable|status`.
fn shell_command(args: &[String]) -> Result<()> {
    let mut config = shell::Config::load();
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    match words.get(1).copied() {
        Some("enable") => {
            let mut folders = Vec::new();
            let mut rest = words[2..].iter();
            while let Some(w) = rest.next() {
                match *w {
                    "--folder" => {
                        let path = rest.next().context("--folder needs a path")?;
                        let path = std::path::Path::new(path)
                            .canonicalize()
                            .with_context(|| format!("can't find {path}"))?;
                        folders.push(path);
                    }
                    other => bail!("unknown option '{other}'"),
                }
            }
            config.enabled = true;
            if !folders.is_empty() {
                config.folders = folders;
            }
            config.save()?;
            println!(
                "The shell is on: your phone's apps can run commands they listed when you installed them."
            );
        }
        Some("disable") => {
            config.enabled = false;
            config.save()?;
            println!("The shell is off.");
            return Ok(());
        }
        Some("status") | None => {}
        Some(other) => bail!("unknown shell command '{other}'\n\n{USAGE}"),
    }
    if config.enabled {
        let folders = if config.folders.is_empty() {
            "your home folder".to_string()
        } else {
            config
                .folders
                .iter()
                .map(|f| f.display().to_string())
                .collect::<Vec<_>>()
                .join(", ")
        };
        println!("Shell: on. Commands may start in {folders}.");
    } else {
        println!("Shell: off. Turn it on with `clipbridge-agent shell enable`.");
    }
    Ok(())
}

/// Prints to the terminal the agent was started from, if any (it's built
/// without a console of its own on Windows).
#[cfg(windows)]
fn attach_console() {
    unsafe extern "system" {
        fn AttachConsole(process_id: u32) -> i32;
    }
    const ATTACH_PARENT_PROCESS: u32 = u32::MAX;
    // SAFETY: a plain Win32 call with no pointers; failing (no parent console) is fine.
    unsafe {
        AttachConsole(ATTACH_PARENT_PROCESS);
    }
}

/// Finds the dongle's serial port by USB vendor/product id.
fn find_port() -> Option<String> {
    let ports = serialport::available_ports().ok()?;
    ports
        .into_iter()
        .filter(|p| {
            matches!(&p.port_type, SerialPortType::UsbPort(u)
                if u.vid == ESPRESSIF_VID && u.pid == CLIPBRIDGE_PID)
        })
        // macOS lists each port as /dev/tty.* and /dev/cu.*; cu doesn't wait for carrier.
        .map(|p| p.port_name)
        .min_by_key(|name| !name.contains("/cu."))
}

fn run(verbose: bool) -> Result<()> {
    let Ok(_lock) = TcpListener::bind(INSTANCE_LOCK) else {
        println!("The ClipBridge agent is already running.");
        return Ok(());
    };
    let mut clipboard = Clipboard::new().context("can't access the clipboard")?;
    println!("ClipBridge agent {} started", env!("CARGO_PKG_VERSION"));

    let mut waiting_reported = false;
    loop {
        let Some(port) = find_port() else {
            if !waiting_reported {
                println!("Waiting for the ClipBridge dongle to be plugged in…");
                waiting_reported = true;
            }
            thread::sleep(RETRY_INTERVAL);
            continue;
        };
        waiting_reported = false;
        if let Err(e) = session(&port, &mut clipboard, verbose) {
            println!("Lost the dongle ({e:#}); reconnecting…");
        }
        thread::sleep(RETRY_INTERVAL);
    }
}

/// Talks to one connected dongle until it goes away.
fn session(port_name: &str, clipboard: &mut Clipboard, verbose: bool) -> Result<()> {
    let builder = serialport::new(port_name, 115_200).timeout(Duration::from_millis(200));
    // Don't lock the port, so flash.sh can still reach the dongle. Unix only:
    // Windows COM ports are always exclusive and serialport has no such option there.
    #[cfg(unix)]
    let builder = builder.exclusive(false);
    let mut port = builder
        .open()
        .with_context(|| format!("can't open {port_name}"))?;
    port.write_data_terminal_ready(true)?;

    let mut reader = BufReader::new(port.try_clone()?);
    let mut last_hello: Option<Instant> = None;
    let mut ready_reported = false;
    let mut line = String::new();
    let mut jobs = shell::Jobs::default();
    let mut popup = pair_popup::PairPopup::default();

    loop {
        if last_hello.is_none_or(|t| t.elapsed() >= HELLO_INTERVAL) {
            send(&mut port, &protocol::hello())?;
            last_hello = Some(Instant::now());
        }

        line.clear();
        match reader.read_line(&mut line) {
            Ok(0) => bail!("port closed"),
            Ok(_) => {}
            Err(e) if e.kind() == io::ErrorKind::TimedOut => continue,
            // Invalid UTF-8 in log output: skip the line rather than drop the session.
            Err(e) if e.kind() == io::ErrorKind::InvalidData => continue,
            Err(e) => return Err(e.into()),
        }

        match protocol::parse(&line) {
            DeviceLine::Ready(version) => {
                if !ready_reported {
                    println!("Connected to ClipBridge on {port_name} (firmware {version})");
                    println!("Clipboard mode is on: text from your phone goes to this clipboard.");
                    ready_reported = true;
                }
            }
            DeviceLine::Clip { id, mime, data } => {
                let reply = match set_clipboard(clipboard, mime, data) {
                    Ok(summary) => {
                        println!("Clipboard set: {summary}");
                        protocol::ack(id)
                    }
                    Err(e) => {
                        println!("Couldn't set clipboard: {e:#}");
                        protocol::nak(id, &format!("{e:#}"))
                    }
                };
                send(&mut port, &reply)?;
            }
            DeviceLine::Get(id) => {
                // Only the paired phone can ask: the dongle checked its encryption first.
                let text = clipboard.get_text().ok();
                let has_image = text.is_none() && clipboard.get_image().is_ok();
                let reply = protocol::get_reply(id, text.as_deref(), has_image);
                match &text {
                    Some(t) if reply.contains(" CLIPBOARD ") => {
                        println!(
                            "Sent this clipboard to your phone ({} characters)",
                            t.chars().count()
                        )
                    }
                    _ => println!(
                        "Your phone asked for the clipboard; nothing to send ({})",
                        reply.trim_end().rsplit(' ').next().unwrap_or("")
                    ),
                }
                send_paced(&mut port, &reply)?;
            }
            DeviceLine::Ping(id) => {
                // Only the paired phone can ask: the dongle checked its encryption first.
                send(&mut port, &protocol::pong(id))?;
            }
            DeviceLine::Run { id, request } => {
                // Settings are read each time, so `shell enable` works without a restart.
                let reply = jobs.handle(&shell::Config::load(), &request);
                send_paced(&mut port, &protocol::runout(id, &reply))?;
            }
            DeviceLine::PairCode(code) => {
                println!("Pairing code {}", pair_popup::spaced(code));
                popup.show(code);
            }
            DeviceLine::PairDone => popup.close(),
            DeviceLine::Malformed(l) => println!("Ignoring malformed line from dongle: {l}"),
            DeviceLine::Log(l) => {
                if verbose && !l.trim().is_empty() {
                    println!("  dongle| {l}");
                }
            }
        }
    }
}

/// Writes a long line in pieces with short pauses, so the dongle's receive buffer
/// keeps up (it drops bytes rather than blocking USB).
fn send_paced(port: &mut Box<dyn SerialPort>, line: &str) -> Result<()> {
    for piece in line.as_bytes().chunks(4096) {
        port.write_all(piece)?;
        port.flush()?;
        std::thread::sleep(Duration::from_millis(2));
    }
    Ok(())
}

fn send(port: &mut Box<dyn SerialPort>, line: &str) -> Result<()> {
    port.write_all(line.as_bytes())?;
    port.flush()?;
    Ok(())
}

/// Returns a short description for the log. Never logs the content itself.
fn set_clipboard(clipboard: &mut Clipboard, mime: &str, data: Vec<u8>) -> Result<String> {
    match mime {
        "text/plain" => {
            let text = String::from_utf8(data).context("text isn't valid UTF-8")?;
            let chars = text.chars().count();
            clipboard.set_text(text).context("clipboard write failed")?;
            Ok(format!("{chars} characters of text"))
        }
        "text/html" => {
            let html = String::from_utf8(data).context("HTML isn't valid UTF-8")?;
            let len = html.len();
            clipboard
                .set_html(html, None)
                .context("clipboard write failed")?;
            Ok(format!("{len} bytes of HTML"))
        }
        "image/png" | "image/jpeg" => {
            let rgba = image::load_from_memory(&data)
                .context("can't decode image")?
                .into_rgba8();
            let (width, height) = rgba.dimensions();
            clipboard
                .set_image(ImageData {
                    width: width as usize,
                    height: height as usize,
                    bytes: rgba.into_raw().into(),
                })
                .context("clipboard write failed")?;
            Ok(format!(
                "{width}×{height} image ({} KB {mime})",
                data.len() / 1024
            ))
        }
        other => bail!("unsupported content type {other}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Writes a real image to the system clipboard; run with `cargo test -- --ignored`.
    #[test]
    #[ignore]
    fn sets_png_on_clipboard() {
        let mut png = Vec::new();
        image::RgbaImage::from_pixel(4, 3, image::Rgba([255, 0, 0, 255]))
            .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
            .unwrap();
        let mut cb = Clipboard::new().unwrap();
        let summary = set_clipboard(&mut cb, "image/png", png).unwrap();
        assert!(summary.starts_with("4×3 image"), "{summary}");
        let back = cb.get_image().unwrap();
        assert_eq!((back.width, back.height), (4, 3));
    }
}
