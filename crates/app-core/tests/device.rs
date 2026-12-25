//! The core against the simulated device, with a real agent behind it.
#![cfg(unix)]

mod common;

use common::{SLOW, rig, rig_with};
use rdbg_app_core::simulator::Options;
use serde_json::json;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

fn pattern(size: usize) -> Vec<u8> {
    (0..size as u32).map(|i| (i.wrapping_mul(31) >> 3) as u8).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn device_tools() {
    // The smallest payload Bluetooth LE allows: every message is split.
    let rig = rig(20, None);
    let status = rig.ok("get_status", json!({})).await;
    assert!(status.contains("\"os\": \"linux\""), "{status}");
    let from = rig.position();
    rig.core.request("choose_system", json!({"system": "windows"})).await.unwrap();
    let found = rig.ok("list_payloads", json!({"search": "fedora kde"})).await;
    assert!(found.contains("fedora-kde") && found.contains("\"system\": \"windows\""), "{found}");
    rig.ok("set_layout", json!({"layout": "us"})).await;
    rig.ok("set_msc_image", json!({"image": "none"})).await;
    rig.event(from, |e| {
        e["status"]["os"] == "windows" && e["status"]["layout"] == "us" && e["status"]["msc_image"] == "none"
    })
    .await;
    assert!(rig.core.request("choose_system", json!({"system": "beos"})).await.is_err());

    assert!(rig.call("set_msc_image", json!({"image": "other"})).await.is_err());

    rig.ok("inject_hid", json!({"keys": ["ctrl", "alt", "delete"]})).await;
    rig.ok("inject_hid", json!({"mouse": {"dx": 5, "dy": -3}})).await;
    // Too long for one control message.
    let long = "Grüße \"\n".repeat(1000);
    rig.ok("inject_hid", json!({"text": long})).await;
    assert!(rig.call("inject_hid", json!({"text": "a", "keys": ["b"]})).await.is_err());
    let log = rig.log.lock().unwrap().clone();
    assert_eq!(log[0], r#"keys ["ctrl","alt","delete"]"#);
    assert_eq!(log[1], r#"mouse {"dx":5,"dy":-3}"#);
    let typed: String = log[2..]
        .iter()
        .map(|line| serde_json::from_str::<String>(line.strip_prefix("text ").unwrap()).unwrap())
        .collect();
    assert_eq!(typed, long);

    let steps = json!([{"keys": ["win", "r"]}, {"text": "a".repeat(300)}, {"delay": 1}]);
    rig.core
        .request("type_steps", json!({"steps": steps}))
        .await
        .unwrap();
    let typed: Vec<String> = rig.log.lock().unwrap()[log.len()..].to_vec();
    assert_eq!(typed.len(), 2, "{typed:?}");
    assert!(
        typed[0].starts_with(r#"typed [{"keys":["win","r"]},{"text":"aaa"#),
        "{typed:?}"
    );

    // Without an agent, agent tools say what to do.
    let error = rig.call("run_command", json!({"command": "true"})).await.unwrap_err();
    assert!(error.contains("fire_payload"), "{error}");
}

#[tokio::test(flavor = "multi_thread")]
async fn rescue_mode_ends_when_the_agent_connects() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let from = rig.position();
    rig.ok("set_msc_image", json!({"image": "rescue"})).await;
    rig.event(from, |e| e["status"]["msc_image"] == "rescue" && e["status"]["agent_connected"] == false).await;
    let from = rig.position();
    rig.event(from, |e| e["status"]["msc_image"] == "agent" && e["status"]["agent_connected"] == true).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn output_of_a_command_arrives_while_it_runs() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let follow = |command: &str, stream: u64, watch: bool| {
        let params = json!({"command": command, "stream": stream, "watch": watch});
        let core = rig.core.clone();
        tokio::spawn(async move { core.request("follow_command", params).await })
    };
    let lines = |stream: u64| {
        let events = rig.events.lock().unwrap();
        let of_stream = events.iter().filter(|e| e["event"] == "lines" && e["stream"] == stream);
        of_stream.flat_map(|e| e["lines"].as_array().unwrap().clone()).collect::<Vec<_>>()
    };
    let code = follow("printf 'one\\ntwo ü\\nno end'; echo not this >&2; exit 3", 1, false).await.unwrap();
    assert_eq!(code, Ok(json!(3)));
    assert_eq!(lines(1), ["one", "two ü"]);

    // "Stop" ends what somebody does, not what the app only watches.
    let from = rig.position();
    let watching = follow("echo first; sleep 2; echo second", 2, true);
    let working = follow("echo working; sleep 60", 3, false);
    rig.event(from, |e| e["stream"] == 2 && e["lines"][0] == "first").await;
    rig.event(from, |e| e["stream"] == 3).await;
    rig.core.request("stop_all", json!({})).await.unwrap();
    assert!(working.await.unwrap().is_err());
    assert_eq!(watching.await.unwrap(), Ok(json!(0)));
    assert_eq!(lines(2), ["first", "second"]);
    let events = rig.events.lock().unwrap();
    let started = events.iter().skip(from).filter(|e| e["state"] == "running");
    assert_eq!(started.map(|e| e["source"].clone()).collect::<Vec<_>>().len(), 2);
}

#[tokio::test(flavor = "multi_thread")]
async fn the_simulated_rescue_system_has_the_modules() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let from = rig.position();
    rig.ok("set_msc_image", json!({"image": "rescue"})).await;
    rig.event(from, |e| e["event"] == "agent" && e["agent"]["name"] == "rescue").await;
    let modules = rig.ok("run_command", json!({"command": "rescue modules"})).await;
    assert!(modules.contains("version\t1\nmodule\tscore\tscore\t"), "{modules}");
    rig.ok("run_command", json!({"command": "rescue-job start health"})).await;
    let params = json!({"command": "rescue-job follow", "stream": 1, "watch": true});
    let core = rig.core.clone();
    let follow = tokio::spawn(async move { core.request("follow_command", params).await });
    rig.event(from, |e| {
        let lines = e["lines"].as_array().into_iter().flatten().filter_map(|line| line.as_str());
        lines.into_iter().any(|line| line.starts_with("out\thealth\t1\tsummary-fail\t"))
    }).await;
    // The end of a check gives a new score, and says what is not known.
    rig.event(from, |e| {
        let lines = e["lines"].as_array().into_iter().flatten().filter_map(|line| line.as_str());
        lines.into_iter().any(|line| line.contains("\tscore\t20\tfail\t") && line.contains("1 of 8 areas"))
    }).await;
    follow.abort();
}

#[tokio::test(flavor = "multi_thread")]
async fn a_share_gets_the_password_and_nobody_else_sees_it() {
    const PASSWORD: &str = "Hunter-2 \"x\" 'y'";
    let rig = rig(244, None);
    rig.start_agent().await;
    let from = rig.position();
    rig.ok("set_msc_image", json!({"image": "rescue"})).await;
    rig.event(from, |e| e["event"] == "agent" && e["agent"]["name"] == "rescue").await;
    let open = |user: &'static str, password: &'static str| {
        let share = json!({"address": "//nas/it's here", "user": user, "password": password});
        rig.core.request("share_open", share)
    };
    let mut refusals = vec![open("", "").await.unwrap_err()];
    assert!(refusals[0].contains("wants a name and a password"), "{refusals:?}");
    refusals.push(open("maria", "wrong").await.unwrap_err());
    assert!(refusals[1].contains("did not accept"), "{refusals:?}");
    refusals.push(open("maria", "Hunter-2\nreboot").await.unwrap_err());
    open("maria", PASSWORD).await.unwrap();
    let shares = rig.ok("run_command", json!({"command": "rescue-share list"})).await;
    assert!(shares.contains("//nas/it's here\t"), "{shares}");
    let left = rig.ok("run_command", json!({"command": "ls -R \"$(dirname \"$(command -v rescue)\")\""})).await;
    assert!(left.contains("shares") && !left.contains("key."), "{left}");
    let kept = "grep -r Hunter \"$(dirname \"$(command -v rescue)\")\" || echo nothing";
    assert!(rig.ok("run_command", json!({"command": kept})).await.contains("nothing"));

    assert!(rig.call("share_open", json!({"address": "//nas/x"})).await.is_err());
    let events = rig.events.lock().unwrap();
    // Without the command of this test that looks for it.
    let events: Vec<_> = events.iter().filter(|e| !e.to_string().contains("grep -r")).collect();
    let seen = format!("{events:?} {refusals:?}");
    assert!(seen.contains("share_open") && seen.contains("maria"), "{seen}");
    assert!(!seen.contains("Hunter") && !seen.contains("wrong"), "{seen}");
}

#[tokio::test(flavor = "multi_thread")]
async fn agent_survives_the_app_coming_and_going() {
    let rig = rig(244, None);
    rig.start_agent().await;
    assert!(rig.ok("list_clients", json!({})).await.contains("USB device"));
    assert!(rig.ok("run_command", json!({"command": "echo one"})).await.contains("one"));

    // The app goes out of range in the middle of a command.
    let core = rig.core.clone();
    let interrupted = tokio::spawn(async move {
        core.call_tool("assistant", "run_command", &json!({"command": "sleep 30"})).await
    });
    tokio::time::sleep(Duration::from_millis(300)).await;
    let from = rig.position();
    rig.core.link_down();
    rig.device.disconnected();
    let error = interrupted.await.unwrap().unwrap_err();
    assert!(error.contains("disconnected"), "{error}");
    assert!(rig.call("get_status", json!({})).await.unwrap_err().contains("not connected"));

    rig.core.link_up(244);
    rig.agent(from).await;
    assert!(rig.ok("run_command", json!({"command": "echo two"})).await.contains("two"));

    // The agent restarts, for example as administrator.
    let from = rig.position();
    rig.device.stop_agent().await;
    rig.event(from, |e| e["event"] == "agent" && e["agent"].is_null()).await;
    rig.device.start_agent();
    rig.agent(from).await;
    assert!(rig.ok("run_command", json!({"command": "echo three"})).await.contains("three"));
}

#[tokio::test(flavor = "multi_thread")]
async fn damaged_data_leads_to_a_new_session() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let from = rig.position();
    let restarts = rig.restarts.load(Ordering::SeqCst);
    // The agent does not know about this; only a new subscription tells it.
    rig.core.received(rdbg_app_core::Channel::Data, &[0, 3, 1, 2, 3]);
    rig.agent(from).await;
    assert_eq!(rig.restarts.load(Ordering::SeqCst), restarts + 1);
    assert!(rig.ok("run_command", json!({"command": "echo again"})).await.contains("again"));
}

#[tokio::test(flavor = "multi_thread")]
async fn stopping_a_call_stops_the_command() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let directory = tempfile::tempdir().unwrap();
    let marker = directory.path().join("marker");
    let command = format!("sleep 2; touch {}", marker.display());
    let core = rig.core.clone();
    let from = rig.position();
    let call = tokio::spawn(async move {
        core.call_tool("mcp", "run_command", &json!({"command": command})).await
    });
    let running = rig.event(from, |e| e["event"] == "activity" && e["state"] == "running").await;
    assert_eq!(running["source"], "mcp");
    tokio::time::sleep(Duration::from_millis(300)).await;
    rig.core.request("stop_all", json!({})).await.unwrap();
    assert_eq!(call.await.unwrap().unwrap_err(), "Stopped by the operator.");
    rig.event(from, |e| e["id"] == running["id"] && e["state"] == "stopped").await;
    tokio::time::sleep(Duration::from_secs(3)).await;
    assert!(!marker.exists(), "the command went on");
}

#[tokio::test(flavor = "multi_thread")]
async fn structured_requests_for_the_ui() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let directory = tempfile::tempdir().unwrap();
    std::fs::write(directory.path().join("a.txt"), "12345").unwrap();
    std::fs::create_dir(directory.path().join("sub")).unwrap();
    let entries = rig
        .core
        .request("list_directory", json!({"path": directory.path()}))
        .await
        .unwrap();
    assert_eq!(entries[0]["name"], "a.txt");
    assert_eq!(entries[0]["size"], 5);
    assert_eq!(entries[1]["directory"], true);

    let session = rig.core.request("session_open", json!({"shell": "bash"})).await.unwrap();
    let write = |input: &str| {
        rig.core.request("session_write", json!({"session": session, "input": input}))
    };
    write("echo a$((40+2))b\r").await.unwrap();
    let mut text = String::new();
    while !text.contains("a42b") {
        let read = rig
            .core
            .request("session_read", json!({"session": session, "wait_ms": 5000}))
            .await
            .unwrap();
        text.push_str(read["text"].as_str().unwrap());
    }
    write("exit 3\r").await.unwrap();
    let ended = loop {
        let read = rig
            .core
            .request("session_read", json!({"session": session, "wait_ms": 5000}))
            .await
            .unwrap();
        if read["ended"] == true {
            break read;
        }
    };
    assert_eq!(ended["code"], 3);
}

/// More than 20 s for each direction. Only silence of that length may end the link.
#[tokio::test(flavor = "multi_thread")]
async fn files_at_100_kbit() {
    let rig = rig(512, Some(SLOW));
    rig.start_agent().await;
    let directory = tempfile::tempdir().unwrap();
    let path = |name: &str| directory.path().join(name).to_string_lossy().into_owned();
    let data = pattern(300_000);
    std::fs::write(path("local"), &data).unwrap();
    let started = Instant::now();
    rig.ok("upload", json!({"local_path": path("local"), "remote_path": path("remote")})).await;
    assert!(started.elapsed() > Duration::from_secs(22), "the pipe was not slow");
    // A command still gets through while a file is on its way.
    let download = async {
        rig.ok("download", json!({"remote_path": path("remote"), "local_path": path("back")})).await;
    };
    let command = async {
        tokio::time::sleep(Duration::from_secs(5)).await;
        let started = Instant::now();
        rig.ok("run_command", json!({"command": "echo hi"})).await;
        started.elapsed()
    };
    let ((), waited) = tokio::join!(download, command);
    assert_eq!(std::fs::read(path("back")).unwrap(), data);
    assert!(waited < Duration::from_secs(5), "a command waited {waited:?} behind a file");
    assert_eq!(rig.restarts.load(Ordering::SeqCst), 1, "the link was dropped");
}

#[tokio::test(flavor = "multi_thread")]
async fn output_at_100_kbit() {
    let rig = rig(512, Some(SLOW));
    rig.start_agent().await;
    // 400 KB: sending takes half a minute after the command itself has ended.
    let out = rig
        .ok("run_command", json!({"command": "seq -w 1 50000; echo the end"}))
        .await;
    assert!(out.starts_with("Exit code: 0\n00001\n"), "{}", &out[..60]);
    assert!(out.ends_with("50000\nthe end\n"), "the end is missing: {}", &out[out.len() - 60..]);
    assert_eq!(rig.restarts.load(Ordering::SeqCst), 1, "the link was dropped");
}

/// A directory listing is one message, so it cannot be cut into chunks.
#[tokio::test(flavor = "multi_thread")]
async fn a_message_of_more_than_20_seconds() {
    let rig = rig(512, Some(SLOW));
    rig.start_agent().await;
    let directory = tempfile::tempdir().unwrap();
    for i in 0..4000 {
        std::fs::write(directory.path().join(format!("{i:04}-{}", "x".repeat(60))), "").unwrap();
    }
    let started = Instant::now();
    let entries = rig
        .core
        .request("list_directory", json!({"path": directory.path()}))
        .await
        .unwrap();
    assert_eq!(entries.as_array().unwrap().len(), 4000);
    assert!(started.elapsed() > Duration::from_secs(21), "took only {:?}", started.elapsed());
    assert_eq!(rig.restarts.load(Ordering::SeqCst), 1, "the link was dropped");
}

#[tokio::test(flavor = "multi_thread")]
async fn background_process_does_not_hold_the_command() {
    let rig = rig(512, None);
    rig.start_agent().await;
    let started = Instant::now();
    let out = rig.ok("run_command", json!({"command": "sleep 20 & echo started"})).await;
    assert!(out.contains("started"), "{out}");
    let out = rig.ok("run_command", json!({"command": "timeout 20 yes & echo started"})).await;
    assert!(out.contains("Exit code: 0"), "{out}");
    assert!(started.elapsed() < Duration::from_secs(10));
}

#[tokio::test(flavor = "multi_thread")]
async fn control_gets_through_while_data_flows() {
    let rig = rig(244, Some(SLOW));
    rig.start_agent().await;
    let content = "x".repeat(60_000);
    let core = rig.core.clone();
    let upload = tokio::spawn(async move {
        core.call_tool("assistant", "file_write", &json!({"path": "/dev/null", "content": content}))
            .await
    });
    tokio::time::sleep(Duration::from_millis(500)).await;
    for _ in 0..10 {
        let started = std::time::Instant::now();
        rig.core.request("live_input", json!({"mouse": {"dx": 1}})).await.unwrap();
        assert!(started.elapsed() < Duration::from_millis(500));
    }
    assert!(!upload.is_finished(), "the upload was meant to be running");
    upload.await.unwrap().unwrap();
}

#[tokio::test(flavor = "multi_thread")]
async fn caps_lock_is_reported_and_buttons_are_released() {
    let rig = rig(244, None);
    rig.ok("inject_hid", json!({"keys": ["capslock"]})).await;
    let refused = rig.call("inject_hid", json!({"text": "a"})).await.unwrap_err();
    assert!(refused.contains("Caps Lock"), "{refused}");
    let refused = rig.call("fire_payload", json!({"system": "ubuntu"})).await.unwrap_err();
    assert!(refused.contains("Caps Lock"), "{refused}");
    rig.ok("inject_hid", json!({"keys": ["capslock"]})).await;
    rig.ok("inject_hid", json!({"text": "a"})).await;

    rig.ok("inject_hid", json!({"mouse": {"buttons": 1}})).await;
    rig.core.request("stop_all", json!({})).await.unwrap();
    rig.core.request("stop_all", json!({})).await.unwrap();
    let mouse: Vec<String> =
        rig.log.lock().unwrap().iter().filter(|line| line.starts_with("mouse")).cloned().collect();
    assert_eq!(mouse, [r#"mouse {"buttons":1}"#, r#"mouse {"buttons":0}"#]);
}

#[tokio::test(flavor = "multi_thread")]
async fn refusals_of_the_device_reach_the_caller() {
    let rig = rig(244, None);
    let refused = rig.call("fire_payload", json!({"system": "bare-linux"})).await.unwrap_err();
    assert!(refused.contains("Only the technician"), "{refused}");

    let rig = rig_with(Options {
        payload: 244,
        bytes_per_second: None,
        sd_card: false,
    });
    let refused = rig
        .call("fire_payload", json!({"system": "ubuntu"}))
        .await
        .unwrap_err();
    assert_eq!(refused, "there is no SD card with keyboard layouts");
    let refused = rig
        .call("inject_hid", json!({"text": "a"}))
        .await
        .unwrap_err();
    assert_eq!(refused, "there is no SD card with keyboard layouts");
    rig.ok("inject_hid", json!({"keys": ["win", "r"]})).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_payload_follows_the_system_and_its_desktop() {
    let rig = rig(244, None);
    rig.ok("fire_payload", json!({"system": "windows", "admin": false})).await;
    assert!(rig.ok("get_status", json!({})).await.contains("\"os\": \"windows\""));
    rig.ok("fire_payload", json!({"system": "arch", "desktop": "sway"})).await;
    assert!(rig.ok("get_status", json!({})).await.contains("\"os\": \"linux\""));
    let log = rig.log.lock().unwrap().concat();
    let (windows, sway) = log.split_once(r#"{"keys":["super","enter"]}"#).unwrap();
    assert!(windows.contains(r#"{"keys":["win","r"]}"#) && !windows.contains("--admin"), "{log}");
    assert!(sway.contains("rdbg.sh --here --admin"), "{log}");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_console_gets_the_password_and_nobody_else_sees_it() {
    const PASSWORD: &str = "Hunter-2 \"x\"";
    let rig = rig(20, None);
    let from = rig.position();
    let ask = |method: &'static str, params: serde_json::Value| rig.core.request(method, params);
    ask("console_open", json!({"console": 6})).await.unwrap();
    let typed = rig.log.lock().unwrap().clone();
    assert_eq!(typed, [r#"keys ["ctrl","alt","f6"]"#, r#"keys ["ctrl","u"]"#, r#"text "yz/""#]);
    ask("console_sign_in", json!({"user": "maria", "password": PASSWORD})).await.unwrap();
    let typed = rig.log.lock().unwrap()[3..].to_vec();
    let enter = r#"keys ["enter"]"#;
    assert_eq!(typed[..5], [
        r#"keys ["ctrl","u"]"#,
        r#"text "maria""#,
        enter,
        &format!("text {}", json!(PASSWORD)),
        enter,
    ]);
    assert!(typed[5].starts_with(r#"typed [{"text":"exec sh -c"#), "{typed:?}");
    assert_eq!(typed.iter().filter(|line| *line == enter).count(), 3);
    rig.agent(from).await;
    // sudo asks again, and only the operator can answer.
    ask("console_password", json!({"password": PASSWORD})).await.unwrap();
    let typed = rig.log.lock().unwrap().clone();
    assert_eq!(typed[typed.len() - 2..], [format!("text {}", json!(PASSWORD)), enter.to_string()]);

    rig.ok("inject_hid", json!({"keys": ["capslock"]})).await;
    let mut refusals = vec![ask("console_password", json!({"password": PASSWORD})).await.unwrap_err()];
    assert!(refusals[0].contains("Caps Lock"), "{refusals:?}");
    for password in ["", "Hunter-2\nreboot"] {
        let sign_in = json!({"user": "maria", "password": password});
        refusals.push(ask("console_sign_in", sign_in).await.unwrap_err());
    }
    for name in ["console_sign_in", "console_password"] {
        assert!(rig.call(name, json!({"user": "maria", "password": "x"})).await.is_err());
    }
    let seen = format!("{:?} {refusals:?}", rig.events.lock().unwrap());
    assert!(seen.contains("console_sign_in") && seen.contains("maria"), "{seen}");
    assert!(!seen.contains("Hunter"), "{seen}");
}

#[tokio::test(flavor = "multi_thread")]
async fn unlocking_and_resetting_a_password_keep_the_secrets_hidden() {
    const KEY: &str = "Zebra77-Giraffe-Wobble";
    const NEW: &str = "Qux! 2026 Flummox \"x\"";
    let rig = rig(246, None);
    rig.start_agent().await;
    let from = rig.position();
    rig.ok("set_msc_image", json!({"image": "rescue"})).await;
    rig.event(from, |e| e["event"] == "agent" && e["agent"]["name"] == "rescue").await;

    // A wrong key does not open it; the right one reveals the Windows on it.
    let unlock = |key: &'static str| {
        rig.core.request("unlock_volume", json!({"device": "/dev/sda1", "key": key}))
    };
    let mut refusals = vec![unlock("wrong").await.unwrap_err()];
    assert!(refusals[0].contains("did not fit"), "{refusals:?}");
    unlock(KEY).await.unwrap();
    let found = rig.ok("run_command", json!({"command": "rescue-passwd find"})).await;
    assert!(found.contains("mapper/rescue-sda1") && found.contains("Felix"), "{found}");

    // Neither is reachable as a tool, and the plan changes nothing.
    assert!(rig.call("reset_password", json!({"system": "/dev/nvme0n1p3", "account": "anna", "password": "p"})).await.is_err());
    assert!(rig.call("unlock_volume", json!({"device": "/dev/sda1", "key": "x"})).await.is_err());
    let plan = rig.ok("run_command", json!({"command": "rescue-passwd plan /dev/nvme0n1p2 Administrator"})).await;
    assert!(plan.contains("kind\twindows") && plan.contains("account.microsoft.com"), "{plan}");

    // Linux: a new password; Windows: cleared with no password.
    let reset = |system: &'static str, account: &'static str, password: &'static str| {
        rig.core.request("reset_password", json!({"system": system, "account": account, "password": password}))
    };
    refusals.push(reset("/dev/nvme0n1p3", "anna", "two\nlines").await.unwrap_err());
    reset("/dev/nvme0n1p3", "anna", NEW).await.unwrap();
    let done = rig.ok("run_command", json!({"command": "sleep 2; timeout 1 rescue-job follow password"})).await;
    assert!(done.contains("ready") && done.contains("is set"), "{done}");
    reset("/dev/nvme0n1p2", "Administrator", "").await.unwrap();

    // Nothing of the key or the new password was left on the PC.
    let kept = "grep -rl -e Zebra -e Giraffe -e Wobble -e Qux -e Flummox \"$(dirname \"$(command -v rescue)\")\" 2>/dev/null; echo end";
    let left = rig.ok("run_command", json!({"command": kept})).await;
    assert!(
        !left.lines().any(|line| line.starts_with('/')),
        "a secret stayed on the PC: {left}"
    );

    // No event carries a secret.
    let events = rig.events.lock().unwrap();
    let events: Vec<_> = events.iter().filter(|e| !e.to_string().contains("grep -r")).collect();
    let seen = format!("{events:?} {refusals:?}");
    assert!(seen.contains("reset_password") && seen.contains("Administrator"), "{seen}");
    assert!(
        !seen.contains("Zebra")
            && !seen.contains("Giraffe")
            && !seen.contains("Wobble")
            && !seen.contains("Qux")
            && !seen.contains("Flummox"),
        "{seen}"
    );
}
