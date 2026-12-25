//! Text helpers: bounded output capture, terminal clean-up, decoding, formatting.

use std::collections::VecDeque;

/// Keeps the first and last part of a byte stream within a size limit.
pub struct Capture {
    head: Vec<u8>,
    tail: VecDeque<u8>,
    half: usize,
    total: usize,
}

impl Capture {
    pub fn new(limit: usize) -> Self {
        Capture {
            head: Vec::new(),
            tail: VecDeque::new(),
            half: (limit / 2).max(1),
            total: 0,
        }
    }

    pub fn push(&mut self, data: &[u8]) {
        self.total += data.len();
        let room = self.half - self.head.len();
        let (to_head, rest) = data.split_at(room.min(data.len()));
        self.head.extend_from_slice(to_head);
        self.tail.extend(rest);
        while self.tail.len() > self.half {
            self.tail.pop_front();
        }
    }

    pub fn is_empty(&self) -> bool {
        self.total == 0
    }

    pub fn render(&self) -> String {
        let tail: Vec<u8> = self.tail.iter().copied().collect();
        let omitted = self.total - self.head.len() - tail.len();
        if omitted == 0 {
            let mut all = self.head.clone();
            all.extend_from_slice(&tail);
            return String::from_utf8_lossy(&all).into_owned();
        }
        format!(
            "{}\n\n[... {} bytes omitted; redirect the output to a file and read parts of it \
             to see everything ...]\n\n{}",
            String::from_utf8_lossy(&self.head),
            omitted,
            String::from_utf8_lossy(&tail)
        )
    }
}

/// Cuts a byte stream into lines.
#[derive(Default)]
pub struct Lines {
    rest: Vec<u8>,
}

impl Lines {
    /// The lines that `data` completes.
    pub fn push(&mut self, data: &[u8]) -> Vec<String> {
        self.rest.extend_from_slice(data);
        let Some(end) = self.rest.iter().rposition(|&byte| byte == b'\n') else {
            return Vec::new();
        };
        let rest = self.rest.split_off(end + 1);
        let whole = std::mem::replace(&mut self.rest, rest);
        whole[..end].split(|&b| b == b'\n').map(|l| String::from_utf8_lossy(l).into_owned()).collect()
    }
}

/// Turn raw terminal output into plain text: escape sequences are removed,
/// cursor jumps become line breaks.
pub fn clean_terminal(raw: &[u8]) -> String {
    let text = String::from_utf8_lossy(raw);
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    let newline = |out: &mut String| {
        if !out.is_empty() && !out.ends_with('\n') {
            out.push('\n');
        }
    };
    while let Some(c) = chars.next() {
        match c {
            '\x1b' => match chars.next() {
                Some('[') => {
                    // CSI: parameters, then one final byte in @..~
                    let mut last = ' ';
                    for p in chars.by_ref() {
                        if ('@'..='~').contains(&p) {
                            last = p;
                            break;
                        }
                    }
                    // Cursor positioning replaces line breaks in ConPTY output.
                    if matches!(last, 'H' | 'f' | 'E' | 'F') {
                        newline(&mut out);
                    }
                }
                Some(']') => {
                    // OSC: ends with BEL or ESC \
                    while let Some(p) = chars.next() {
                        if p == '\x07' {
                            break;
                        }
                        if p == '\x1b' {
                            chars.next_if_eq(&'\\');
                            break;
                        }
                    }
                }
                Some('(' | ')' | '#') => {
                    chars.next();
                }
                _ => {}
            },
            '\r' => {
                if chars.peek() != Some(&'\n') {
                    newline(&mut out);
                }
            }
            '\n' => out.push('\n'),
            '\t' => out.push('\t'),
            '\x08' => {
                if !out.ends_with('\n') {
                    out.pop();
                }
            }
            c if c.is_control() => {}
            c => out.push(c),
        }
    }
    // Trailing spaces come from terminals padding lines.
    let mut cleaned = String::with_capacity(out.len());
    for (i, line) in out.split('\n').enumerate() {
        if i > 0 {
            cleaned.push('\n');
        }
        cleaned.push_str(line.trim_end_matches(' '));
    }
    cleaned
}

/// Decode file content. Returns the text and a note when the file is not UTF-8.
pub fn decode_text(bytes: &[u8]) -> Result<(String, Option<&'static str>), String> {
    let utf16 = |bytes: &[u8], le: bool| {
        let units: Vec<u16> = bytes
            .as_chunks::<2>().0.iter()
            .map(|c| {
                if le {
                    u16::from_le_bytes([c[0], c[1]])
                } else {
                    u16::from_be_bytes([c[0], c[1]])
                }
            })
            .collect();
        String::from_utf16_lossy(&units)
    };
    if let Some(rest) = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]) {
        return Ok((String::from_utf8_lossy(rest).into_owned(), None));
    }
    if let Some(rest) = bytes.strip_prefix(&[0xFF, 0xFE]) {
        return Ok((utf16(rest, true), Some("UTF-16 LE")));
    }
    if let Some(rest) = bytes.strip_prefix(&[0xFE, 0xFF]) {
        return Ok((utf16(rest, false), Some("UTF-16 BE")));
    }
    let zeros = bytes.iter().filter(|&&b| b == 0).count();
    if zeros == 0 {
        return Ok(match std::str::from_utf8(bytes) {
            Ok(s) => (s.to_string(), None),
            // Not UTF-8: show every byte as the Latin-1 character.
            Err(_) => (
                bytes.iter().map(|&b| b as char).collect(),
                Some("not UTF-8, shown as Latin-1"),
            ),
        });
    }
    // UTF-16 without a byte order mark: ASCII text has a zero in every odd byte.
    let odd_zeros = bytes.iter().skip(1).step_by(2).filter(|&&b| b == 0).count();
    if bytes.len() >= 4 && odd_zeros * 10 >= bytes.len() / 2 * 7 && zeros - odd_zeros <= bytes.len() / 40
    {
        return Ok((utf16(bytes, true), Some("UTF-16 LE")));
    }
    Err("this is a binary file; use download to copy it to the laptop".to_string())
}

pub fn fmt_size(n: u64) -> String {
    const UNITS: [&str; 4] = ["KB", "MB", "GB", "TB"];
    if n < 1024 {
        return format!("{n} B");
    }
    let mut value = n as f64 / 1024.0;
    let mut unit = 0;
    while value >= 1024.0 && unit < UNITS.len() - 1 {
        value /= 1024.0;
        unit += 1;
    }
    format!("{value:.1} {}", UNITS[unit])
}

/// Seconds since the Unix epoch as "YYYY-MM-DD HH:MM" (UTC).
pub fn fmt_time(secs: u64) -> String {
    let days = (secs / 86400) as i64;
    let rem = secs % 86400;
    // Civil-from-days (Howard Hinnant).
    let z = days + 719468;
    let era = z.div_euclid(146097);
    let doe = z.rem_euclid(146097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + if month <= 2 { 1 } else { 0 };
    format!(
        "{year:04}-{month:02}-{day:02} {:02}:{:02}",
        rem / 3600,
        rem % 3600 / 60
    )
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// PowerShell writes its errors as XML ("CLIXML") when nobody looks at a
/// console, together with its progress bars. Leaves the text of the errors.
pub fn readable_errors(raw: &str) -> String {
    const START: &str = "#< CLIXML";
    const END: &str = "</Objs>";
    let mut out = String::new();
    let mut rest = raw;
    while let Some(start) = rest.find(START) {
        out.push_str(&rest[..start]);
        rest = &rest[start + START.len()..];
        let (xml, after) = match rest.find(END) {
            Some(end) => (&rest[..end], &rest[end + END.len()..]),
            None => (rest, ""),
        };
        for part in xml.split("<S S=\"").skip(1) {
            let text = part.split_once("\">").map_or("", |(_, text)| text);
            out.push_str(&unescape(text.split("</S>").next().unwrap_or_default()));
        }
        rest = after;
    }
    out.push_str(rest);
    if raw.contains(START) {
        out.trim().to_string()
    } else {
        out
    }
}

/// `_x000D_` is a UTF-16 unit, `&lt;` a character.
fn unescape(xml: &str) -> String {
    let mut units: Vec<u16> = Vec::new();
    let mut rest = xml;
    while let Some(first) = rest.chars().next() {
        let unit = rest
            .strip_prefix("_x")
            .and_then(|hex| hex.get(..5))
            .and_then(|hex| hex.strip_suffix('_'))
            .and_then(|hex| u16::from_str_radix(hex, 16).ok());
        if let Some(unit) = unit {
            units.push(unit);
            rest = &rest[7..];
        } else {
            units.extend(first.encode_utf16(&mut [0; 2]).iter());
            rest = &rest[first.len_utf8()..];
        }
    }
    String::from_utf16_lossy(&units)
        .replace("\r\n", "\n")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capture_keeps_head_and_tail() {
        let mut c = Capture::new(10);
        c.push(b"0123456789");
        assert_eq!(c.render(), "0123456789");
        c.push(b"abcdefgh");
        let r = c.render();
        assert!(r.starts_with("01234\n"));
        assert!(r.ends_with("defgh"));
        assert!(r.contains("8 bytes omitted"));
    }

    #[test]
    fn terminal_cleanup() {
        let raw = b"\x1b[?25l\x1b[2J\x1b[m\x1b[HPS C:\\> dir\x1b[K\r\n\x1b]0;title\x07 one  \r\n\x1b[5;1Htwo\x1b[32m!\x1b[0m\rthree";
        assert_eq!(clean_terminal(raw), "PS C:\\> dir\n one\ntwo!\nthree");
    }

    #[test]
    fn decoding() {
        assert_eq!(decode_text("häl".as_bytes()).unwrap(), ("häl".to_string(), None));
        let utf16: Vec<u8> = [0xFF, 0xFE]
            .into_iter()
            .chain("hi ä".encode_utf16().flat_map(|u| u.to_le_bytes()))
            .collect();
        assert_eq!(decode_text(&utf16).unwrap().0, "hi ä");
        assert_eq!(decode_text(&utf16[2..]).unwrap().0, "hi ä");
        assert_eq!(decode_text(&[b'h', 0xE4]).unwrap().0, "hä");
        assert!(decode_text(&[0, 1, 2, 3, 0, 0, 9, 9]).is_err());
    }

    #[test]
    fn formatting() {
        assert_eq!(fmt_time(0), "1970-01-01 00:00");
        assert_eq!(fmt_time(1_795_514_640), "2026-11-24 10:04");
        assert_eq!(fmt_size(512), "512 B");
        assert_eq!(fmt_size(1536), "1.5 KB");
    }

    #[test]
    fn errors_of_powershell_are_text() {
        let xml = "#< CLIXML\r\n<Objs Version=\"1.1.0.1\" xmlns=\"x\"><Obj S=\"progress\" RefId=\"0\">\
            <I64 N=\"SourceId\">1</I64></Obj><S S=\"Error\">a &lt;b&gt; &amp;lt; \u{e4}_x000D__x000A_</S>\
            <S S=\"Error\">    + _xyz_x000D__x000A_</S></Objs>";
        assert_eq!(readable_errors(xml), "a <b> &lt; \u{e4}\n    + _xyz");
        assert_eq!(
            readable_errors(&format!("native\n{xml}")),
            "native\na <b> &lt; \u{e4}\n    + _xyz"
        );
        assert_eq!(
            readable_errors("#< CLIXML\r\n<Objs><Obj S=\"progress\"></Obj></Objs>"),
            ""
        );
        assert_eq!(readable_errors("oops\n"), "oops\n");
    }
}
