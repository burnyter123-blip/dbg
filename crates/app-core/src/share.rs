//! Three things the operator does on the PC in the rescue system, from the app
//! only, never as a tool: open a network share, open an encrypted disk with its
//! key, and set a new password for an account. Like the requests in `console.rs`,
//! Claude and MCP clients can neither call these nor see any of it.
//!
//! Every secret (a share password, a disk key, a new login password) goes through
//! a one-time pipe that `rescue-share key` makes on the PC, so it is in no
//! command, no file and no log. It is not kept here, and it is in no event, no
//! result and no error.

use crate::Core;
use crate::client::{Client, unexpected};
use rdbg_proto::{Request, Response};
use serde_json::{Value, json};
use std::time::Duration;

const MAKES_PIPE: Duration = Duration::from_secs(15);
/// A server, disk or job that is slow answers late.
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

/// The value of a line `KIND VALUE` in what a tool of the rescue system says.
fn value(output: &str, kind: &str) -> Option<String> {
    let line = output.lines().find_map(|line| line.strip_prefix(kind)?.strip_prefix('\t'))?;
    line.split('\t').next().map(str::to_string)
}

/// Runs a tool of the rescue system and gives the value of `kind`, or what it
/// complains about.
async fn ask(client: &Client, program: &str, words: &[&str], kind: &str, limit: Duration) -> Result<String, String> {
    let words: Vec<String> = words.iter().map(|word| quote(word)).collect();
    let command = format!("{program} {}", words.join(" "));
    let output = client.exec("sh", &command, None, limit).await?.output.stdout.render();
    value(&output, kind).ok_or_else(|| {
        value(&output, "error").unwrap_or_else(|| "The rescue system did not answer.".to_string())
    })
}

async fn send_secret(client: &Client, pipe: &str, secret: &str) -> Result<(), String> {
    // Without `append` the agent would make a file if the pipe is gone.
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
        // What the activity list may show, picked one by one.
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

    /// Opens an encrypted volume with the key its owner gives, so the reset,
    /// files and clone tools can read it. The key never becomes an argument.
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

    /// Starts the password-reset job with the new password from a one-time pipe.
    /// The job shows on the screen and in the activity, like a repair; the app
    /// follows it through `rescue-job follow`. The password is in no argument.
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
