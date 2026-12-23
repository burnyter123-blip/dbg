use rdbg_hub::Hub;

fn main() {
    let mut port = std::env::var("RDBG_PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(rdbg_proto::PORT);
    let mut autonet = std::env::var_os("RDBG_NO_AUTONET").is_none();
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--port" => {
                if let Some(p) = args.next().and_then(|p| p.parse().ok()) {
                    port = p;
                }
            }
            "--no-autonet" => autonet = false,
            "-h" | "--help" => {
                println!(
                    "rdbg-hub {} - MCP server (stdio) that rdbg agents connect to\n\n\
                     Usage: rdbg-hub [--port N] [--no-autonet]\n\n\
                     --no-autonet  do not switch a LAN port without DHCP to direct-cable mode\n\n\
                     Register it in Claude Code:\n  claude mcp add rdbg -- /path/to/rdbg-hub",
                    env!("CARGO_PKG_VERSION")
                );
                return;
            }
            other => eprintln!("rdbg-hub: ignoring unknown option {other}"),
        }
    }
    let runtime = tokio::runtime::Runtime::new().expect("tokio runtime");
    runtime.block_on(async {
        let hub = Hub::start(port);
        #[cfg(target_os = "linux")]
        if autonet && hub.listen_error.is_none() {
            rdbg_hub::autonet::spawn(hub.clone());
        }
        rdbg_hub::mcp::serve_stdio(hub).await;
    });
    #[cfg(target_os = "linux")]
    rdbg_hub::autonet::shutdown();
    let _ = autonet;
    // Reading stdin blocks a runtime thread; don't wait for it.
    runtime.shutdown_background();
}
