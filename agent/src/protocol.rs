//! Agent side of the "#CB1" line protocol (docs/protocol.md). Lines without
//! the prefix are the dongle's log output.

use base64::Engine;
use base64::engine::general_purpose::STANDARD;

pub const PREFIX: &str = "#CB1 ";

#[derive(Debug, PartialEq)]
pub enum DeviceLine<'a> {
    /// Reply to HELLO, with the firmware version.
    Ready(&'a str),
    /// Clipboard content to set.
    Clip {
        id: &'a str,
        mime: &'a str,
        data: Vec<u8>,
    },
    /// A protocol line we couldn't make sense of.
    Malformed(&'a str),
    /// Anything else: the dongle's log output.
    Log(&'a str),
}

pub fn parse(line: &str) -> DeviceLine<'_> {
    let line = line.trim_end_matches(['\r', '\n']);
    let Some(rest) = line.strip_prefix(PREFIX) else {
        return DeviceLine::Log(line);
    };
    let mut parts = rest.splitn(4, ' ');
    match parts.next() {
        Some("READY") => DeviceLine::Ready(parts.next().unwrap_or("")),
        Some("CLIP") => {
            let (Some(id), Some(mime), Some(b64)) = (parts.next(), parts.next(), parts.next())
            else {
                return DeviceLine::Malformed(line);
            };
            match STANDARD.decode(b64) {
                Ok(data) => DeviceLine::Clip { id, mime, data },
                Err(_) => DeviceLine::Malformed(line),
            }
        }
        _ => DeviceLine::Malformed(line),
    }
}

pub fn hello() -> String {
    format!(
        "{PREFIX}HELLO {}/{}\n",
        env!("CARGO_PKG_NAME"),
        env!("CARGO_PKG_VERSION")
    )
}

pub fn ack(id: &str) -> String {
    format!("{PREFIX}ACK {id}\n")
}

pub fn nak(id: &str, reason: &str) -> String {
    // The reason is the last field, but keep it on one line.
    format!("{PREFIX}NAK {id} {}\n", reason.replace(['\r', '\n'], " "))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_clip() {
        let line = "#CB1 CLIP 7 text/plain aGVsbG8sIENsaXBCcmlkZ2U=\n";
        assert_eq!(
            parse(line),
            DeviceLine::Clip {
                id: "7",
                mime: "text/plain",
                data: b"hello, ClipBridge".to_vec()
            }
        );
    }

    #[test]
    fn parses_ready_and_logs() {
        assert_eq!(
            parse("#CB1 READY e176ee3\r\n"),
            DeviceLine::Ready("e176ee3")
        );
        let log = "I (7731) agent: agent connected (test/0)";
        assert_eq!(parse(log), DeviceLine::Log(log));
    }

    #[test]
    fn rejects_bad_clips() {
        assert!(matches!(
            parse("#CB1 CLIP 1 text/plain"),
            DeviceLine::Malformed(_)
        ));
        assert!(matches!(
            parse("#CB1 CLIP 1 text/plain !!!"),
            DeviceLine::Malformed(_)
        ));
        assert!(matches!(parse("#CB1 WAT"), DeviceLine::Malformed(_)));
    }

    #[test]
    fn formats_replies() {
        assert!(hello().starts_with("#CB1 HELLO clipbridge-agent/"));
        assert_eq!(ack("3"), "#CB1 ACK 3\n");
        assert_eq!(nak("3", "no\nclipboard"), "#CB1 NAK 3 no clipboard\n");
    }
}
