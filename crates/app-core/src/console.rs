use crate::{Core, catalog};
use serde_json::{Value, json};
use std::time::Duration;

const PROBE: &str = "yz/";
const CONSOLE_OPENS: Duration = Duration::from_millis(2000);
const PASSWORD_PROMPT: Duration = Duration::from_millis(3000);
const SIGNING_IN: Duration = Duration::from_millis(5000);
const PAUSE: Duration = Duration::from_millis(300);
const LAST_CONSOLE: u64 = 12;

fn check(text: &str, name: &str) -> Result<(), String> {
    if text.is_empty() {
        return Err(format!("the {name} is empty"));
    }
    if text.chars().any(char::is_control) {
        return Err(format!("the {name} contains a character that cannot be typed"));
    }
    Ok(())
}

fn field<'a>(params: &'a Value, name: &str) -> Result<&'a str, String> {
    params[name].as_str().ok_or_else(|| format!("missing `{name}`"))
}

impl Core {
    pub(crate) async fn console_request(&self, method: &str, params: &Value) -> Result<Value, String> {
        let shown: Value = ["console", "user"]
            .into_iter()
            .filter_map(|key| Some((key.to_string(), params.get(key)?.clone())))
            .collect::<serde_json::Map<_, _>>()
            .into();
        let work = async {
            match method {
                "console_open" => self.console_open(params).await,
                "console_clear" => self.press_keys(&["ctrl", "u"]).await,
                "console_sign_in" => self.console_sign_in(params).await,
                "console_password" => self.type_password(field(params, "password")?).await,
                _ => Err(format!("unknown method `{method}`")),
            }
            .map(|()| "Typed.".to_string())
        };
        self.activity.run("operator", method, &shown, work).await.map(|_| Value::Null)
    }

    async fn press_keys(&self, keys: &[&str]) -> Result<(), String> {
        self.device_request("inject_hid", json!({"keys": keys})).await.map(|_| ())
    }

    async fn type_line(&self, text: &str) -> Result<(), String> {
        self.device_request("inject_hid", json!({"text": text})).await?;
        self.press_keys(&["enter"]).await
    }

    async fn console_open(&self, params: &Value) -> Result<(), String> {
        let console = params["console"].as_u64().filter(|n| (1..=LAST_CONSOLE).contains(n));
        let console = console.ok_or("bad `console`")?;
        self.press_keys(&["ctrl", "alt", &format!("f{console}")]).await?;
        tokio::time::sleep(CONSOLE_OPENS).await;
        if params["again"] == true {
            for _ in 0..2 {
                self.press_keys(&["ctrl", "c"]).await?;
                tokio::time::sleep(CONSOLE_OPENS).await;
            }
        }
        self.press_keys(&["ctrl", "u"]).await?;
        self.device_request("inject_hid", json!({"text": PROBE})).await.map(|_| ())
    }

    async fn console_sign_in(&self, params: &Value) -> Result<(), String> {
        let (user, password) = (field(params, "user")?, field(params, "password")?);
        check(user, "user name")?;
        check(password, "password")?;
        self.press_keys(&["ctrl", "u"]).await?;
        self.type_line(user).await?;
        tokio::time::sleep(PASSWORD_PROMPT).await;
        self.type_password(password).await?;
        tokio::time::sleep(SIGNING_IN).await;
        let command = catalog::command_text("console", true);
        self.type_steps(&json!([{"text": command}])).await?;
        tokio::time::sleep(PAUSE).await;
        self.press_keys(&["enter"]).await
    }

    async fn type_password(&self, password: &str) -> Result<(), String> {
        check(password, "password")?;
        self.type_line(password).await.map_err(|problem| {
            if problem.contains("U+") {
                "the keyboard layout lacks a character of the password".to_string()
            } else {
                problem
            }
        })
    }
}
