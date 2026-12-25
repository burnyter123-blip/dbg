#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Key {
    Up,
    Down,
    Left,
    Right,
    PageUp,
    PageDown,
    First,
    Last,
    Enter,
    Space,
    Back,
    Erase,
    Next,
    Previous,
    Text,
}

const KNOWN: [(&[u8], Key); 16] = [
    (b"\x1b[A", Key::Up),
    (b"\x1b[B", Key::Down),
    (b"\x1b[C", Key::Right),
    (b"\x1b[D", Key::Left),
    (b"\x1b[1~", Key::First),
    (b"\x1b[4~", Key::Last),
    (b"\x1b[5~", Key::PageUp),
    (b"\x1b[6~", Key::PageDown),
    (b"\x1b[Z", Key::Previous),
    (b"\x1b\t", Key::Previous),
    (b"\r", Key::Enter),
    (b"\n", Key::Enter),
    (b"\t", Key::Next),
    (b" ", Key::Space),
    (b"\x7f", Key::Erase),
    (b"\x08", Key::Erase),
];

pub fn parse(typed: &[u8]) -> (Option<Key>, usize) {
    for (bytes, key) in KNOWN {
        if typed.starts_with(bytes) {
            return (Some(key), bytes.len());
        }
    }
    if typed.starts_with(b"\x1b[") {
        let last = (2..typed.len()).find(|at| (typed[*at] >= b'A' && *at > 2) || typed[*at] == b'~');
        return (None, last.map_or(typed.len(), |last| last + 1));
    }
    if typed[0] == 0x1b {
        return (Some(Key::Back), 1);
    }
    if typed[0] < 32 {
        return (None, 1);
    }
    let length = match typed[0] {
        0xf0.. => 4,
        0xe0.. => 3,
        0xc0.. => 2,
        _ => 1,
    };
    (Some(Key::Text), length.min(typed.len()))
}
