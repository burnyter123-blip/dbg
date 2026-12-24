//! What the device types, in steps: `{"keys": ["win", "r"]}`,
//! `{"text": "..."}` and `{"delay": 500}`.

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
}

#[cfg(test)]
mod tests {
    use super::*;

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
