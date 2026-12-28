use crate::Core;
use crate::client::Client;
use serde_json::{Value, json};
use std::time::Duration;

const MAKES_PIPE: Duration = Duration::from_secs(15);
const OPENS: Duration = Duration::from_secs(120);
const STARTS: Duration = Duration::from_secs(15);

fn fields<'a, const COUNT: usize>(params: &'a Value, names: [&str; COUNT]) -> [&'a str; COUNT] {
    names.map(|name| params[name].as_str().unwrap_or_default())
}

fn is_untypable(text: &str) -> bool {
    text.chars().any(char::is_control)
}

fn refuse(is_bad: bool, name: &str) -> Result<(), String> {
    if is_bad { Err(format!("The {name} cannot be used. Type it again.")) } else { Ok(()) }
}

fn check(text: &str, name: &str) -> Result<(), String> {
    refuse(text.is_empty() || text.starts_with('-') || is_untypable(text), name)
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

async fn ask_with_secret(
    client: &Client,
    program: &str,
    words: &[&str],
    secret: &str,
    kind: &str,
    limit: Duration,
) -> Result<String, String> {
    let pipe = ask(client, "rescue-share", &["key"], "key", MAKES_PIPE).await?;
    let words = [words, &[&pipe]].concat();
    let asked = ask(client, program, &words, kind, limit);
    let line = format!("{secret}\n").into_bytes();
    let (answer, ()) = tokio::try_join!(asked, client.write_file(&pipe, None, line))?;
    Ok(answer)
}

impl Core {
    pub(crate) async fn open_share(&self, params: &Value) -> Result<Value, String> {
        let [address, user, password] = fields(params, ["address", "user", "password"]);
        let client = self.hub.client()?;
        let work = async {
            check(address, "address")?;
            if user.is_empty() {
                return ask(&client, "rescue-share", &["open", address], "share", OPENS).await;
            }
            check(user, "name")?;
            refuse(is_untypable(password), "password")?;
            let words = ["open", address, user];
            ask_with_secret(&client, "rescue-share", &words, password, "share", OPENS).await
        };
        let shown = json!({"address": address, "user": user});
        self.activity.run("operator", "share_open", &shown, work).await.map(|_| Value::Null)
    }

    pub(crate) async fn unlock_volume(&self, params: &Value) -> Result<Value, String> {
        let [device, key] = fields(params, ["device", "key"]);
        let client = self.hub.client()?;
        let work = async {
            check(device, "disk")?;
            refuse(key.is_empty() || is_untypable(key), "key")?;
            ask_with_secret(&client, "rescue-unlock", &["open", device], key, "open", OPENS).await
        };
        let shown = json!({"device": device});
        self.activity.run("operator", "unlock_volume", &shown, work).await.map(|_| Value::Null)
    }

    pub(crate) async fn reset_password(&self, params: &Value) -> Result<Value, String> {
        let [system, account, password] = fields(params, ["system", "account", "password"]);
        let client = self.hub.client()?;
        let work = async {
            check(system, "disk")?;
            check(account, "account")?;
            refuse(is_untypable(password), "password")?;
            let words = ["start", "password", system, account];
            ask_with_secret(&client, "rescue-job", &words, password, "started", STARTS).await
        };
        let shown = json!({"system": system, "account": account});
        self.activity.run("operator", "reset_password", &shown, work).await.map(|_| Value::Null)
    }
}
