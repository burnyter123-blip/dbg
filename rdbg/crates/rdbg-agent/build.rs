fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    // The manifest enables modern control styles and declares DPI awareness.
    if std::env::var_os("CARGO_CFG_WINDOWS").is_some() {
        embed_manifest::embed_manifest(
            embed_manifest::new_manifest("Rdbg.Agent")
                .dpi_awareness(embed_manifest::manifest::DpiAwareness::System),
        )
        .expect("embed manifest");
    }
}
