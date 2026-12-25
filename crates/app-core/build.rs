fn main() {
    let sources = ["flasher.c", "hash.c", "card.c"].map(|name| format!("../../flasher/{name}"));
    for path in sources.iter().map(String::as_str).chain(["../../flasher/flasher.h", "../../flasher/hash.h", "../../flasher/card.h"]) {
        println!("cargo:rerun-if-changed={path}");
    }
    cc::Build::new().files(&sources).compile("flasher");
}
