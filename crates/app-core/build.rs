fn main() {
    println!("cargo:rerun-if-changed=../../flasher");
    let sources = ["flasher.c", "hash.c", "card.c"].map(|name| format!("../../flasher/{name}"));
    cc::Build::new().files(sources).compile("flasher");
}
