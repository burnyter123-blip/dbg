fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if std::env::var_os("CARGO_CFG_WINDOWS").is_some() {
        embed_manifest::embed_manifest(
            embed_manifest::new_manifest("Rdbg.Agent")
                .dpi_awareness(embed_manifest::manifest::DpiAwareness::PerMonitorV2),
        )
        .expect("embed manifest");
        println!("cargo:rerun-if-changed=rdbg.ico");
        winresource::WindowsResource::new()
            .set_icon("rdbg.ico")
            .set("ProductName", "rdbg")
            .set("FileDescription", "rdbg - Remote Debug")
            .compile()
            .expect("embed icon");
    }
}
