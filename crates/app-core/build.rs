fn main() {
    let sources = ["flasher.c", "hash.c"].map(|name| format!("../../flasher/{name}"));
    for path in sources.iter().map(String::as_str).chain(["../../flasher/flasher.h", "../../flasher/hash.h"]) {
        println!("cargo:rerun-if-changed={path}");
    }
    cc::Build::new().files(&sources).compile("flasher");
}
