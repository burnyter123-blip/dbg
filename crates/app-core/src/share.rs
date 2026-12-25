use crate::Core;
use crate::client::{Client, unexpected};
use rdbg_proto::{Request, Response};
use serde_json::{Value, json};
use std::time::Duration;

const MAKES_PIPE: Duration = Duration::from_secs(15);
const OPENS: Duration = Duration::from_secs(120);
const STARTS: Duration = Duration::from_secs(15);

fn check(text: &str, name: &str) -> Result<(), String> {
    if text.is_empty() || text.starts_with('-') || text.chars().any(char::is_control) {
        return Err(format!("The {name} cannot be used. Type it again."));
    }
    Ok(())
}

fn quote(word: &str) -> String {
    format!("'{}'", word.replace('\'', r"'\''"))
}

fn value(output: &str, kind: &str) -> Option<String> {
    let line = output.lines().find_map(|line| line.strip_prefix(kind)?.strip_prefix('\t'))?;
    line.split('\t').next().map(str::to_string)
}

async fn ask(client: &Client, program: &str, words: &[&str], kind: &str, limit: Duration) -> Result<String, String> {
    let words: Vec<String> = words.iter().map(|word| quote(word)).collect();
    let command = format!("{program} {}", words.join(" "));
    let output = client.exec("sh", &command, None, limit).await?.output.stdout.render();
    value(&output, kind).ok_or_else(|| {
        value(&output, "error").unwrap_or_else(|| "The rescue system did not answer.".to_string())
    })
}

async fn send_secret(client: &Client, pipe: &str, secret: &str) -> Result<(), String> {
    let body = Request::FsWrite {
        path: pipe.to_string(),
        offset: 0,
        data: format!("{secret}\n").into_bytes(),
        truncate: false,
        append: true,
    };
    match client.request(body).await? {
        Response::Ok => Ok(()),
        other => Err(unexpected(other)),
    }
}

impl Core {
    pub(crate) async fn open_share(&self, params: &Value) -> Result<Value, String> {
        let field = |name: &str| params[name].as_str().unwrap_or_default();
        let (address, user, password) = (field("address"), field("user"), field("password"));
        let shown = json!({"address": address, "user": user});
        let client = self.hub.client()?;
        let work = async {
            check(address, "address")?;
            if user.is_empty() {
                return ask(&client, "rescue-share", &["open", address], "share", OPENS).await;
            }
            check(user, "name")?;
            if password.chars().any(char::is_control) {
                return Err("The password cannot be used. Type it again.".to_string());
            }
            let pipe = ask(&client, "rescue-share", &["key"], "key", MAKES_PIPE).await?;
            let words = ["open", address, user, &pipe];
            let open = ask(&client, "rescue-share", &words, "share", OPENS);
            let (opened, ()) = tokio::try_join!(open, send_secret(&client, &pipe, password))?;
            Ok(opened)
        };
        self.activity.run("operator", "share_open", &shown, work).await.map(|_| Value::Null)
    }

    pub(crate) async fn unlock_volume(&self, params: &Value) -> Result<Value, String> {
        let field = |name: &str| params[name].as_str().unwrap_or_default();
        let (device, key) = (field("device"), field("key"));
        let shown = json!({"device": device});
        let client = self.hub.client()?;
        let work = async {
            check(device, "disk")?;
            if key.is_empty() || key.chars().any(char::is_control) {
                return Err("The key cannot be used. Type it again.".to_string());
            }
            let pipe = ask(&client, "rescue-share", &["key"], "key", MAKES_PIPE).await?;
            let words = ["open", device, &pipe];
            let open = ask(&client, "rescue-unlock", &words, "open", OPENS);
            let (opened, ()) = tokio::try_join!(open, send_secret(&client, &pipe, key))?;
            Ok(opened)
        };
        self.activity.run("operator", "unlock_volume", &shown, work).await.map(|_| Value::Null)
    }

    pub(crate) async fn reset_password(&self, params: &Value) -> Result<Value, String> {
        let field = |name: &str| params[name].as_str().unwrap_or_default();
        let (system, account, password) = (field("system"), field("account"), field("password"));
        let shown = json!({"system": system, "account": account});
        let client = self.hub.client()?;
        let work = async {
            check(system, "disk")?;
            check(account, "account")?;
            if password.chars().any(char::is_control) {
                return Err("The password cannot be used. Type it again.".to_string());
            }
            let pipe = ask(&client, "rescue-share", &["key"], "key", MAKES_PIPE).await?;
            let words = ["start", "password", system, account, &pipe];
            let start = ask(&client, "rescue-job", &words, "started", STARTS);
            let (started, ()) = tokio::try_join!(start, send_secret(&client, &pipe, password))?;
            Ok(started)
        };
        self.activity.run("operator", "reset_password", &shown, work).await.map(|_| Value::Null)
    }
}
