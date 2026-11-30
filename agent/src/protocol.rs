//! Agent side of the "#CB1" line protocol (docs/protocol.md). Lines without
//! the prefix are the dongle's log output.

use base64::Engine;
use base64::engine::general_purpose::STANDARD;

pub const PREFIX: &str = "#CB1 ";

/// Most clipboard bytes sent to the phone (CB_REPLY_MAX in firmware).
pub const REPLY_MAX: usize = 64 * 1024;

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
    /// The phone wants this computer's clipboard; the id goes back in the reply.
    Get(&'a str),
    /// The phone is checking the agent is there; answer with [`pong`].
    Ping(&'a str),
    /// Show this pairing code (6 digits) until [`DeviceLine::PairDone`].
    PairCode(&'a str),
    /// Pairing was confirmed or gave up: close the code window.
    PairDone,
    /// A command request from the phone (JSON, docs/app-commands.md); answer with [`runout`].
    Run { id: &'a str, request: Vec<u8> },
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
        Some("GET") => match parts.next() {
            Some(id) if is_request_id(id) => DeviceLine::Get(id),
            _ => DeviceLine::Malformed(line),
        },
        Some("PING") => match parts.next() {
            Some(id) if is_request_id(id) => DeviceLine::Ping(id),
            _ => DeviceLine::Malformed(line),
        },
        Some("PAIRCODE") => match parts.next() {
            Some(code) if code.len() == 6 && code.bytes().all(|b| b.is_ascii_digit()) => {
                DeviceLine::PairCode(code)
            }
            _ => DeviceLine::Malformed(line),
        },
        Some("PAIRDONE") => DeviceLine::PairDone,
        Some("RUN") => match (parts.next(), parts.next()) {
            (Some(id), Some(b64)) if is_request_id(id) => match STANDARD.decode(b64) {
                Ok(request) => DeviceLine::Run { id, request },
                Err(_) => DeviceLine::Malformed(line),
            },
            _ => DeviceLine::Malformed(line),
        },
        _ => DeviceLine::Malformed(line),
    }
}

/// A request id from the phone: 8 bytes as hex.
fn is_request_id(id: &str) -> bool {
    id.len() == 16 && id.bytes().all(|b| b.is_ascii_hexdigit())
}

/// What the agent is, for the phone: `clipbridge-agent/0.2.0 macos/aarch64`.
pub fn identity() -> String {
    format!(
        "{}/{} {}/{}",
        env!("CARGO_PKG_NAME"),
        env!("CARGO_PKG_VERSION"),
        std::env::consts::OS,
        std::env::consts::ARCH
    )
}

/// The answer to PING.
pub fn pong(id: &str) -> String {
    format!("{PREFIX}PONG {id} {}\n", identity())
}

/// The answer to RUN: the reply JSON.
pub fn runout(id: &str, reply: &str) -> String {
    format!("{PREFIX}RUNOUT {id} {}\n", STANDARD.encode(reply))
}

/// What this agent can do beyond the basics, listed after the version in HELLO.
pub const CAPABILITIES: &str = "paircode";

pub fn hello() -> String {
    format!(
        "{PREFIX}HELLO {}/{} {CAPABILITIES}\n",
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

/// The answer to GET: the clipboard's text, or NONE with why there's nothing to send.
/// Only text goes to the phone for now.
pub fn get_reply(id: &str, text: Option<&str>, has_image: bool) -> String {
    match text {
        Some(t) if !t.is_empty() && t.len() <= REPLY_MAX => {
            format!("{PREFIX}CLIPBOARD {id} text/plain {}\n", STANDARD.encode(t))
        }
        Some(t) if t.len() > REPLY_MAX => format!("{PREFIX}NONE {id} too-large\n"),
        _ if has_image => format!("{PREFIX}NONE {id} image\n"),
        _ => format!("{PREFIX}NONE {id} empty\n"),
    }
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
    fn parses_get() {
        assert_eq!(
            parse("#CB1 GET 0011223344556677\n"),
            DeviceLine::Get("0011223344556677")
        );
        assert!(matches!(parse("#CB1 GET 0011"), DeviceLine::Malformed(_)));
        assert!(matches!(
            parse("#CB1 GET 00112233445566zz"),
            DeviceLine::Malformed(_)
        ));
        assert!(matches!(parse("#CB1 GET"), DeviceLine::Malformed(_)));
    }

    #[test]
    fn parses_and_answers_ping() {
        assert_eq!(
            parse("#CB1 PING 00112233aabbccdd\n"),
            DeviceLine::Ping("00112233aabbccdd")
        );
        assert!(matches!(parse("#CB1 PING 12"), DeviceLine::Malformed(_)));
        let reply = pong("00112233aabbccdd");
        assert!(reply.starts_with("#CB1 PONG 00112233aabbccdd clipbridge-agent/"));
        assert!(reply.ends_with('\n'));
        assert_eq!(reply.trim_end().split(' ').count(), 5);
    }

    #[test]
    fn parses_run_and_answers_it() {
        assert_eq!(
            parse("#CB1 RUN 00112233aabbccdd eyJvcCI6InN0YXR1cyJ9\n"),
            DeviceLine::Run {
                id: "00112233aabbccdd",
                request: br#"{"op":"status"}"#.to_vec()
            }
        );
        assert!(matches!(
            parse("#CB1 RUN 00112233aabbccdd !!"),
            DeviceLine::Malformed(_)
        ));
        assert!(matches!(
            parse("#CB1 RUN 12 e30="),
            DeviceLine::Malformed(_)
        ));
        assert_eq!(
            runout("00112233aabbccdd", "{}"),
            "#CB1 RUNOUT 00112233aabbccdd e30=\n"
        );
    }

    #[test]
    fn answers_get() {
        let id = "0011223344556677";
        assert_eq!(
            get_reply(id, Some("hello, ClipBridge"), false),
            "#CB1 CLIPBOARD 0011223344556677 text/plain aGVsbG8sIENsaXBCcmlkZ2U=\n"
        );
        assert_eq!(
            get_reply(id, Some(""), false),
            format!("#CB1 NONE {id} empty\n")
        );
        assert_eq!(
            get_reply(id, None, false),
            format!("#CB1 NONE {id} empty\n")
        );
        assert_eq!(get_reply(id, None, true), format!("#CB1 NONE {id} image\n"));
        let big = "x".repeat(REPLY_MAX + 1);
        assert_eq!(
            get_reply(id, Some(&big), false),
            format!("#CB1 NONE {id} too-large\n")
        );
        let max = "x".repeat(REPLY_MAX);
        assert!(get_reply(id, Some(&max), false).starts_with("#CB1 CLIPBOARD "));
    }

    #[test]
    fn parses_pairing_lines() {
        assert_eq!(
            parse("#CB1 PAIRCODE 012345\n"),
            DeviceLine::PairCode("012345")
        );
        assert!(matches!(
            parse("#CB1 PAIRCODE 12345"),
            DeviceLine::Malformed(_)
        ));
        assert!(matches!(
            parse("#CB1 PAIRCODE 12345a"),
            DeviceLine::Malformed(_)
        ));
        assert_eq!(parse("#CB1 PAIRDONE\r\n"), DeviceLine::PairDone);
    }

    #[test]
    fn formats_replies() {
        assert!(hello().starts_with("#CB1 HELLO clipbridge-agent/"));
        assert!(hello().ends_with(" paircode\n"));
        assert_eq!(ack("3"), "#CB1 ACK 3\n");
        assert_eq!(nak("3", "no\nclipboard"), "#CB1 NAK 3 no clipboard\n");
    }
}
