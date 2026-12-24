//! What the device types. The app holds the payloads and sends their steps:
//! `{"keys": ["win", "r"]}`, `{"text": "..."}` and `{"delay": 500}`.

use crate::Core;
use serde_json::{Value, json};

/// Limits of the firmware for one request.
const MAX_STEPS: usize = 32;
const MAX_DELAY_MS: u64 = 10_000;
/// One request types for a few seconds at most, so that stopping works between
/// two of them, and its JSON stays far below 4096 bytes.
const MAX_REQUEST_MS: u64 = 5_000;
const KEY_MS: u64 = 20;
const TEXT_PIECE: usize = 200;

/// These start the agent from the device's drive.
const START: [(&str, &str); 4] = [
    ("linux-run", include_str!("../payloads/linux-run.json")),
    ("linux-run-admin", include_str!("../payloads/linux-run-admin.json")),
    ("windows-run", include_str!("../payloads/windows-run.json")),
    ("windows-run-admin", include_str!("../payloads/windows-run-admin.json")),
];

fn read(json: &str) -> Value {
    serde_json::from_str(json).expect("payloads are tested")
}

pub fn list() -> Value {
    START
        .iter()
        .map(|(id, json)| {
            let payload = read(json);
            json!({"id": id, "name": payload["name"], "os": payload["os"]})
        })
        .collect()
}

/// Splits long texts and delays, and groups the steps into requests.
fn requests(steps: &[Value]) -> Result<Vec<Vec<Value>>, String> {
    let mut pieces = Vec::new();
    for step in steps {
        if let Some(text) = step["text"].as_str() {
            let characters: Vec<char> = text.chars().collect();
            for piece in characters.chunks(TEXT_PIECE) {
                let duration = piece.len() as u64 * KEY_MS;
                pieces.push((duration, json!({"text": piece.iter().collect::<String>()})));
            }
        } else if let Some(mut delay) = step["delay"].as_u64() {
            while delay > 0 {
                let piece = delay.min(MAX_DELAY_MS);
                pieces.push((piece, json!({"delay": piece})));
                delay -= piece;
            }
        } else if step["keys"].is_array() {
            pieces.push((KEY_MS, step.clone()));
        } else {
            return Err("every step needs exactly one of keys, text, delay".to_string());
        }
    }
    let mut requests: Vec<Vec<Value>> = Vec::new();
    let mut total = 0;
    for (duration, piece) in pieces {
        match requests.last_mut() {
            Some(last) if last.len() < MAX_STEPS && total + duration <= MAX_REQUEST_MS => {
                last.push(piece);
                total += duration;
            }
            _ => {
                requests.push(vec![piece]);
                total = duration;
            }
        }
    }
    Ok(requests)
}

impl Core {
    /// Type the steps on the PC's keyboard.
    pub(crate) async fn type_steps(&self, steps: &Value) -> Result<String, String> {
        let steps = steps.as_array().ok_or("steps must be a list")?;
        for request in requests(steps)? {
            self.device_request("fire_payload", json!({"steps": request})).await?;
        }
        Ok("Typed.".to_string())
    }

    pub(crate) async fn fire_start_payload(&self, id: &str) -> Result<String, String> {
        let (_, json) = START
            .iter()
            .find(|(name, _)| *name == id)
            .ok_or_else(|| format!("there is no payload `{id}`"))?;
        let payload = read(json);
        let status = self.refresh_status().await?;
        if payload["os"] != status["os"] {
            return Err(if payload["os"] == "windows" {
                "this payload is for Windows, but the device is set to Linux".to_string()
            } else {
                "this payload is for Linux, but the device is set to Windows".to_string()
            });
        }
        self.type_steps(&payload["steps"]).await?;
        Ok(format!("Typed payload `{id}`. Use list_clients with wait_s to wait for the agent."))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn start_payloads_end_with_enter() {
        for (id, json) in START {
            let payload = read(json);
            assert!(id.starts_with(payload["os"].as_str().unwrap()));
            let steps = payload["steps"].as_array().unwrap();
            // Whatever the command brings up is answered by the person at the PC.
            let enters = steps.iter().filter(|step| step["keys"] == json!(["enter"])).count();
            assert_eq!((enters, &steps[steps.len() - 1]), (1, &json!({"keys": ["enter"]})));
            // The limit of the Run window.
            assert!(steps.iter().all(|step| step["text"].as_str().unwrap_or("").len() <= 259));
        }
    }

    #[test]
    fn long_payloads_become_several_requests() {
        let text = "ä\"x".repeat(1000);
        let steps = [json!({"keys": ["win"]}), json!({"text": text}), json!({"delay": 25_000})];
        let requests = requests(&steps).unwrap();
        assert!(requests.iter().all(|request| request.len() <= MAX_STEPS));
        assert!(requests.iter().all(|request| json!(request).to_string().len() < 2000));
        let all = requests.concat();
        let typed: String = all.iter().filter_map(|step| step["text"].as_str()).collect();
        assert_eq!(typed, text);
        assert_eq!(all.iter().filter_map(|step| step["delay"].as_u64()).sum::<u64>(), 25_000);
        assert_eq!(all[0], steps[0]);
    }

    #[test]
    fn many_steps_become_several_requests() {
        let steps = vec![json!({"keys": ["tab"]}); 70];
        assert_eq!(requests(&steps).unwrap().iter().map(Vec::len).collect::<Vec<_>>(), [32, 32, 6]);
        assert!(requests(&[json!({"click": 1})]).is_err());
        assert!(requests(&[]).unwrap().is_empty());
    }
}
