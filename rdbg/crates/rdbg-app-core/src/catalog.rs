//! The systems a PC can run and how the agent is started on each of them.
//! `catalog.json` is the one source for the app, Claude and the website.
//!
//! What a system needs depends on its desktop: the keys that open a run dialog
//! or a terminal, and the command that is typed there.

use crate::Core;
use serde_json::{Value, json};
use std::sync::LazyLock;

const CATALOG: &str = include_str!("../catalog.json");
/// The desktop of a system that has none.
const CONSOLE: &str = "console";
/// More than this is no answer to a search.
const MAX_FOUND: usize = 12;
/// Between the text and Enter. Run dialogs look for suggestions first.
const SETTLE_MS: u64 = 1500;

static ALL: LazyLock<Value> =
    LazyLock::new(|| serde_json::from_str(CATALOG).expect("the catalog is tested"));

pub fn all() -> &'static Value {
    &ALL
}

fn entries(key: &str) -> &'static [Value] {
    ALL[key].as_array().expect("the catalog is tested")
}

fn find(key: &str, id: &str) -> Option<&'static Value> {
    entries(key).iter().find(|entry| entry["id"] == id)
}

fn texts(value: &'static Value) -> impl Iterator<Item = &'static str> {
    value.as_array().into_iter().flatten().filter_map(Value::as_str)
}

pub struct Start {
    pub os: &'static str,
    /// Null on a console, where somebody has to sign in first.
    pub steps: Value,
}

/// How to start the agent on `system`. Any desktop is allowed, because people
/// install others; without one it is the usual one of the system.
pub fn start(system: &str, desktop: Option<&str>, admin: bool) -> Result<Start, String> {
    let system = find("systems", system).ok_or_else(|| {
        format!("there is no system `{system}`; list_payloads finds the right id")
    })?;
    let usual = texts(&system["desktops"]).next().expect("the catalog is tested");
    let desktop = desktop.unwrap_or(usual);
    let desktop = find("desktops", desktop)
        .filter(|found| found["os"] == system["os"])
        .ok_or_else(|| format!("there is no desktop `{desktop}` for {}", system["name"]))?;
    let steps = if desktop["id"] == CONSOLE {
        Value::Null
    } else {
        let command = desktop["command"].as_str().expect("the catalog is tested");
        json!([
            {"keys": desktop["keys"]},
            {"delay": desktop["wait"]},
            {"text": command_text(command, admin)},
            {"delay": SETTLE_MS},
            {"keys": ["enter"]},
        ])
    };
    Ok(Start { os: system["os"].as_str().expect("the catalog is tested"), steps })
}

pub fn command_text(command: &str, admin: bool) -> String {
    let text = ALL["commands"][command].as_str().expect("the catalog is tested");
    text.replace("{admin}", if admin { " --admin" } else { "" })
}

/// Short, for a model: without a search only the ids, otherwise what fits.
fn list(search: &str, chosen: &Value) -> Value {
    let words: Vec<String> = search.to_lowercase().split_whitespace().map(str::to_string).collect();
    if words.is_empty() {
        let ids: Vec<&str> = entries("systems").iter().filter_map(|s| s["id"].as_str()).collect();
        return json!({"chosen_in_the_app": chosen, "systems": ids.join(", ")});
    }
    let mut found: Vec<Value> = entries("systems")
        .iter()
        .filter(|system| {
            let about = format!(
                "{} {} {} {}",
                system["id"].as_str().unwrap_or(""),
                system["name"].as_str().unwrap_or(""),
                texts(&system["search"]).collect::<Vec<_>>().join(" "),
                texts(&system["desktops"]).collect::<Vec<_>>().join(" "),
            )
            .to_lowercase();
            words.iter().all(|word| about.contains(word))
        })
        .map(|system| {
            let mut entry = json!({
                "system": system["id"],
                "name": system["name"],
                "desktops": system["desktops"],
            });
            if let Some(note) = system.get("note") {
                entry["note"] = note.clone();
            }
            entry
        })
        .collect();
    let more = found.len().saturating_sub(MAX_FOUND);
    found.truncate(MAX_FOUND);
    let mut result = json!({"chosen_in_the_app": chosen, "found": found});
    if more > 0 {
        result["more"] = json!(more);
    }
    result
}

impl Core {
    pub(crate) fn list_payloads(&self, arguments: &Value) -> String {
        let chosen = self.chosen_system.lock().unwrap().clone();
        let found = list(arguments["search"].as_str().unwrap_or(""), &chosen);
        serde_json::to_string_pretty(&found).expect("JSON value")
    }

    /// The operator says what the PC runs.
    pub(crate) async fn choose_system(&self, params: &Value) -> Result<(), String> {
        let system = params["system"].as_str().ok_or("missing `system`")?;
        let desktop = params["desktop"].as_str();
        let start = start(system, desktop, true)?;
        *self.chosen_system.lock().unwrap() = json!({"system": system, "desktop": desktop});
        self.set_mode(start.os).await
    }

    /// The device shows the name of the system on its screen.
    async fn set_mode(&self, os: &str) -> Result<(), String> {
        if self.refresh_status().await?["os"] != os {
            self.device_request("set_mode", json!({"os": os})).await?;
            self.refresh_status().await?;
        }
        Ok(())
    }

    pub(crate) async fn fire_payload(&self, arguments: &Value) -> Result<String, String> {
        let system = arguments["system"].as_str().ok_or("missing argument `system`")?;
        let admin = arguments["admin"].as_bool().unwrap_or(true);
        let start = start(system, arguments["desktop"].as_str(), admin)?;
        if start.steps.is_null() {
            return Err("Without a desktop somebody has to sign in on a console first. Only the \
                technician can do that, with the start page of the app."
                .to_string());
        }
        self.set_mode(start.os).await?;
        self.type_steps(&start.steps).await?;
        Ok("Typed the command. Use list_clients with wait_s to wait for the agent.".to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    /// Every character of `text` is on the keyboard of the dongle.
    fn assert_typeable(text: &str) {
        for layout in [
            include_str!("../../../../sdcard/card/layouts/de.txt"),
            include_str!("../../../../sdcard/card/layouts/us.txt"),
        ] {
            let keys: HashSet<char> = layout
                .lines()
                .filter(|line| !line.starts_with("//"))
                .filter_map(|line| line.chars().next())
                .collect();
            for character in text.chars().filter(|c| *c != ' ') {
                assert!(keys.contains(&character), "{character} of {text}");
            }
        }
    }

    #[test]
    fn commands_can_be_typed() {
        for (name, _) in ALL["commands"].as_object().unwrap() {
            for admin in [true, false] {
                let text = command_text(name, admin);
                assert_typeable(&text);
                assert!(!text.contains("{admin}"), "{text}");
                if name == "run" {
                    // Xfce replaces $NAME itself, in quotes as well, but not ${NAME}.
                    let mut after = text.split('$').skip(1);
                    assert!(after.all(|rest| rest.starts_with(['(', '{'])), "{text}");
                }
                if name != "windows" {
                    // Shells of all kinds read it, so everything special is
                    // in one pair of quotes. csh replaces ! even there.
                    assert_eq!(text.matches('\'').count(), 2, "{text}");
                    assert!(!text.contains(['!', '\\']), "{text}");
                }
            }
        }
    }

    #[test]
    fn starts_end_with_enter() {
        for system in entries("systems") {
            for desktop in texts(&system["desktops"]).map(Some).chain([None]) {
                let start = start(system["id"].as_str().unwrap(), desktop, true).unwrap();
                let Some(steps) = start.steps.as_array() else {
                    assert_eq!(system["desktops"], json!([CONSOLE]));
                    continue;
                };
                // Whatever the command brings up is answered by the person at the PC.
                let enters = steps.iter().filter(|step| step["keys"] == json!(["enter"])).count();
                assert_eq!((enters, &steps[steps.len() - 1]), (1, &json!({"keys": ["enter"]})));
                // The limit of the Run window.
                assert!(steps.iter().all(|step| step["text"].as_str().unwrap_or("").len() < 259));
                assert!(steps[2]["text"].as_str().unwrap().contains("--admin"));
            }
        }
        assert!(start("beos", None, true).is_err_and(|e| e.contains("beos")));
        assert!(start("ubuntu", Some("windows"), true).is_err());
        assert!(start("ubuntu", Some("sway"), false).is_ok());
    }

    #[test]
    fn entries_are_complete() {
        let unique = |key: &str| {
            let ids: HashSet<&str> = entries(key).iter().map(|e| e["id"].as_str().unwrap()).collect();
            assert_eq!(ids.len(), entries(key).len(), "{key}");
            ids
        };
        let (families, desktops) = (unique("families"), unique("desktops"));
        unique("systems");
        for desktop in entries("desktops") {
            assert!(ALL["commands"][desktop["command"].as_str().unwrap()].is_string(), "{desktop}");
            assert!(!desktop["name"].as_str().unwrap().is_empty());
            assert!(texts(&desktop["read"]).all(|link| link.starts_with("https://")), "{desktop}");
        }
        for system in entries("systems") {
            let id = system["id"].as_str().unwrap();
            assert!(families.contains(system["family"].as_str().unwrap()), "{id}");
            assert!(texts(&system["desktops"]).count() > 0, "{id}");
            assert!(texts(&system["desktops"]).all(|desktop| desktops.contains(desktop)), "{id}");
            // Null where no logo has a clear licence.
            assert!(system["logo"].is_string() || system["logo"] == Value::Null, "{id}");
            // Whatever nobody has tried says where it was read.
            let tested = system["tested"].as_array().unwrap();
            assert!(!tested.is_empty() || texts(&system["read"]).count() > 0, "{id}");
            for test in tested {
                assert!(desktops.contains(test["desktop"].as_str().unwrap()), "{id}");
                assert!(test["version"].is_string() && test["on"].is_string(), "{id}");
            }
        }
        let linux = entries("systems")
            .iter()
            .filter(|s| s["os"] == "linux" && !["other-linux", "bare-linux"].contains(&s["id"].as_str().unwrap()))
            .count();
        assert!(linux >= 25, "only {linux}");
    }

    #[test]
    fn a_search_stays_short() {
        let all = list("", &Value::Null).to_string();
        assert!(all.contains("ubuntu, ") && all.len() < 1500, "{} bytes", all.len());
        let mint = list("Mint", &Value::Null);
        assert_eq!(mint["found"][0]["system"], "linux-mint");
        assert!(list("e", &Value::Null)["found"].as_array().unwrap().len() <= MAX_FOUND);
        assert_eq!(list("beos", &Value::Null)["found"], json!([]));
        assert!(list("server", &Value::Null).to_string().contains("bare-linux"));
    }
}
