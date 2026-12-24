//! The operator opens a network share on the PC in the rescue system. A request
//! of the app only, never a tool, like those in `console.rs`.
//!
//! The password goes through a pipe that `rescue-share key` makes on the PC, so
//! it is in no command, no file and no log. It is not kept here, and it is in
//! no event, no result and no error.

use crate::Core;
use crate::client::{Client, unexpected};
use rdbg_proto::{Request, Response};
use serde_json::{Value, json};
use std::time::Duration;

const MAKES_PIPE: Duration = Duration::from_secs(15);
/// A server that is not there answers late.
const OPENS: Duration = Duration::from_secs(120);

fn check(text: &str, name: &str) -> Result<(), String> {
    if text.is_empty() || text.starts_with('-') || text.chars().any(char::is_control) {
        return Err(format!("The {name} cannot be used. Type it again."));
    }
    Ok(())
}

fn quote(word: &str) -> String {
    format!("'{}'", word.replace('\'', r"'\''"))
}

/// The value of a line `KIND VALUE` in what a tool of the rescue system says.
fn value(output: &str, kind: &str) -> Option<String> {
    let line = output.lines().find_map(|line| line.strip_prefix(kind)?.strip_prefix('\t'))?;
    line.split('\t').next().map(str::to_string)
}

/// Runs `rescue-share` and gives the value of `kind`, or what it complains about.
async fn ask(client: &Client, words: &[&str], kind: &str, limit: Duration) -> Result<String, String> {
    let words: Vec<String> = words.iter().map(|word| quote(word)).collect();
    let command = format!("rescue-share {}", words.join(" "));
    let output = client.exec("sh", &command, None, limit).await?.output.stdout.render();
    value(&output, kind).ok_or_else(|| {
        value(&output, "error").unwrap_or_else(|| "The rescue system cannot open shares.".to_string())
    })
}

async fn send_password(client: &Client, pipe: &str, password: &str) -> Result<(), String> {
    // Without `append` the agent would make a file if the pipe is gone.
    let body = Request::FsWrite {
        path: pipe.to_string(),
        offset: 0,
        data: format!("{password}\n").into_bytes(),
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
        // What the activity list may show, picked one by one.
        let shown = json!({"address": address, "user": user});
        let client = self.hub.client()?;
        let work = async {
            check(address, "address")?;
            if user.is_empty() {
                return ask(&client, &["open", address], "share", OPENS).await;
            }
            check(user, "name")?;
            if password.chars().any(char::is_control) {
                return Err("The password cannot be used. Type it again.".to_string());
            }
            let pipe = ask(&client, &["key"], "key", MAKES_PIPE).await?;
            let words = ["open", address, user, &pipe];
            let open = ask(&client, &words, "share", OPENS);
            let (opened, ()) = tokio::try_join!(open, send_password(&client, &pipe, password))?;
            Ok(opened)
        };
        self.activity.run("operator", "share_open", &shown, work).await.map(|_| Value::Null)
    }
}
