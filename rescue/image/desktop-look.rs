use std::collections::BTreeMap;
use std::path::Path;
use std::{env, fs};

const COLOURS: [(&str, &str); 11] = [
    ("#15539e", "#4a4a4a"), ("#1b1b1b", "#2c2c2c"), ("#0a0a0a", "#2c2c2c"), ("#1e1e1e", "#171717"), ("#373737", "#2c2c2c"),
    ("#353535", "#262626"), ("#2d2d2d", "#1c1c1c"), ("#282828", "#1c1c1c"), ("#393939", "#303030"), ("#eeeeec", "#fafafa"),
    ("#3a90eb", "#fafafa"),
];
const SETTINGS: [(&str, &str); 12] = [
    ("window.color", "#171717"), ("inactive.window.color", "#171717"), ("base.color", "#111111"), ("inactive.base.color", "#111111"),
    ("alt.base.color", "#151515"), ("inactive.alt.base.color", "#151515"), ("button.color", "#262626"), ("highlight.color", "#3a3a3a"),
    ("inactive.highlight.color", "#3a3a3a"), ("link.color", "#4cc38a"), ("link.visited.color", "#b0b0b0"), ("disabled.text.color", "#6e6e6e"),
];
const ICON_CHANGES: [(&str, &str); 2] = [("currentColor", "#d4d4d4"), ("stroke-width=\"2\"", "stroke-width=\"1.75\"")];

fn main() {
    let [kvantum, lucide, names, target] = env::args().skip(1).collect::<Vec<_>>().try_into().expect("KVANTUM LUCIDE NAMES TARGET");
    make_style(&kvantum, &format!("{target}/usr/share/Kvantum/rescue"));
    make_icons(&lucide, &read(&names), &format!("{target}/usr/share/icons/rescue"));
}

fn make_style(kvantum: &str, folder: &str) {
    write(&format!("{folder}/rescue.svg"), &replace(&read(&format!("{kvantum}/KvGnomeDark.svg")), &COLOURS));
    let settings = replace(&read(&format!("{kvantum}/KvGnomeDark.kvconfig")), &COLOURS);
    let lines = settings.lines().map(|line| match line.split_once('=') {
        Some((key, value)) => {
            let own = SETTINGS.iter().find(|(name, _)| *name == key).map(|(_, colour)| *colour);
            format!("{key}={}\n", own.unwrap_or(if value == "white" { "#fafafa" } else { value }))
        }
        None => format!("{line}\n"),
    });
    write(&format!("{folder}/rescue.kvconfig"), &lines.collect::<String>());
}

fn make_icons(lucide: &str, names: &str, folder: &str) {
    let mut kinds: BTreeMap<&str, BTreeMap<&str, &str>> = BTreeMap::new();
    for line in names.lines() {
        let [kind, icon, words] = line.split('\t').collect::<Vec<_>>().try_into().expect("KIND ICON NAMES");
        for word in words.split(' ') {
            assert!(kinds.entry(kind).or_default().insert(word, icon).is_none(), "{word} is there twice");
        }
    }
    let list = kinds.keys().copied().collect::<Vec<_>>().join(",");
    let mut index = format!("[Icon Theme]\nName=rescue\nInherits=hicolor\nDirectories={list}\n");
    for (kind, icons) in &kinds {
        index += &format!("\n[{kind}]\nSize=24\nMinSize=16\nMaxSize=256\nType=Scalable\n");
        for (word, icon) in icons {
            let drawing = read(&format!("{lucide}/{icon}.svg"));
            let drawing: String = drawing.lines().filter(|line| !line.contains("@license")).map(|line| format!("{line}\n")).collect();
            write(&format!("{folder}/{kind}/{word}.svg"), &replace(&drawing, &ICON_CHANGES));
        }
    }
    write(&format!("{folder}/index.theme"), &index);
}

fn replace(text: &str, changes: &[(&str, &str)]) -> String {
    changes.iter().fold(text.to_string(), |text, (old, new)| text.replace(old, new))
}

fn read(path: &str) -> String {
    fs::read_to_string(path).unwrap_or_else(|error| panic!("{path}: {error}"))
}

fn write(path: &str, content: &str) {
    fs::create_dir_all(Path::new(path).parent().unwrap()).unwrap();
    fs::write(path, content).unwrap();
}
