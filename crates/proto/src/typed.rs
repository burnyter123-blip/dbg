const LIMIT: usize = 400;

pub fn lines(typed: &mut Vec<u8>, data: &[u8]) -> Vec<String> {
    let mut lines = Vec::new();
    let mut bytes = data.iter().copied().peekable();
    while let Some(byte) = bytes.next() {
        match byte {
            b'\r' | b'\n' => {
                let line = String::from_utf8_lossy(typed).trim().to_string();
                typed.clear();
                if !line.is_empty() {
                    lines.push(line);
                }
            }
            0x7f | 0x08 => {
                while typed.pop().is_some_and(|last| last & 0xc0 == 0x80) {}
            }
            0x1b => {
                if bytes.next_if(|next| matches!(next, b'[' | b'O')).is_some() {
                    while bytes.next().is_some_and(|next| !(0x40..=0x7e).contains(&next)) {}
                }
            }
            0x03 | 0x15 => typed.clear(),
            byte if byte >= 0x20 && typed.len() < LIMIT => typed.push(byte),
            _ => {}
        }
    }
    lines
}
