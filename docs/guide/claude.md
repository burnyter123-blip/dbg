# Claude and MCP

Claude can use the same tools as you: run commands, read files and, if you allow it, look at the screen. Describe the problem, and it looks for the cause.

<Screenshot name="phone-claude" alt="Claude in the app: it finds out that the print spooler was stopped and starts it again" is-phone />

## Connect Claude in the app

Open “Settings”, then “Claude”. There are two ways:

- **Subscription**: choose “Connect Claude”, sign in on the page that opens and paste the code into the app.
- **API key**: paste a key from the Claude Console.

You can choose between Claude Opus 5.6, Sonnet 5.6, Fable 5.2 and Haiku 5.5. Opus 5.6 and Fable 5.2 need an API organization whose data is kept for 30 days.

The key is kept in the Android Keystore, or in the keyring of your Linux desktop.

::: warning What leaves your phone
Your messages go to `api.anthropic.com`, together with the output of every command that Claude runs and every file it reads. Ask the owner of the PC before you use Claude on it.
:::

## What Claude may do

- Every command appears in the chat and in the window on the PC.
- Claude cannot answer the question of Windows for administrator rights. It asks you or the person at the PC.
- Claude can start the agent on a PC with a desktop. It cannot sign in on a [text console](/guide/bare-linux). Only you can do that in the app, and Claude does not see the password.
- It cannot see the screen until you turn on “Let Claude see the screen and use the pointer” in the settings. Everything that is visible on the screen then goes to the API. The setting applies from the next new chat. A chat holds at most 100 pictures.

## In the rescue system

Claude knows the tools of the [rescue system](/guide/rescue) too: the checks, the crashes of Windows, copying files, cloning a disk and the repair of a Linux. It is told to show you the plan and ask you before a repair or a clone, because they write to a disk. If a network share needs a password, open it in the app or on the screen of the PC yourself. Claude does not see the password, but it can use the open share.

## Claude Code

On Linux, the app can offer its tools to Claude Code over MCP. Android does not have this.

1. Open “Settings”, then “Claude Code (MCP)”, and turn on “MCP server”.
2. Choose “Copy command” and run the command in a terminal. It looks like this:

```sh
claude mcp add --transport http rdbg http://127.0.0.1:47610/mcp \
  --header "Authorization: Bearer TOKEN"
```

The server only listens on your own computer and needs the token. You can change the port and create a new token in the settings.

| Tools | For |
|---|---|
| `list_clients` | The connected PC |
| `run_command` | One command |
| `session_open`, `session_send`, `session_read`, `session_close` | A shell that stays open |
| `file_read`, `file_write`, `file_edit`, `file_list`, `file_stat`, `file_delete`, `file_mkdir`, `file_move` | Files |
| `upload`, `download` | Whole files between your computer and the PC |
| `get_status`, `set_layout`, `set_msc_image` | The dongle |
| `list_payloads` | Searches the [supported systems](/guide/systems), and tells which one you have chosen |
| `fire_payload` | Starts the agent on such a system |
| `inject_hid` | Keys and mouse |
| `screenshot`, `pointer` | The screen, if you have allowed it |
