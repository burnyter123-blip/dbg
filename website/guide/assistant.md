# Assistant and MCP

The assistant is an AI that can use the same tools as you: run commands, read files and, if you allow it, look at the screen. Describe the problem, and it looks for the cause. You choose who runs it: Claude, ChatGPT, another provider or your own server.

<Screenshot name="phone-assistant" alt="The assistant in the app: it finds out that the print spooler was stopped and starts it again" is-phone />

## Connect a provider

Open “Settings”, choose “Add a provider” and pick one. You can connect several.

| Provider | You need |
|---|---|
| Claude | A Claude subscription, or an API key |
| ChatGPT | A ChatGPT plan, or an API key from OpenAI |
| Gemini, Mistral, Grok, DeepSeek, Groq, OpenRouter | An API key |
| Ollama | The address of the computer it runs on |
| OpenAI-compatible | The address of any server with the Chat Completions API, such as LM Studio or vLLM, and its key if it has one |

- **Claude subscription**: sign in on the page that opens and paste the code into the app.
- **ChatGPT plan**: sign in on the page that opens. The app continues by itself. If it does not, copy the address that the browser ends on into the app.
- **Your own server**: `computer:1234` is enough, the app adds `http://` and `/v1`. Ollama only listens on its own computer at first. Set `OLLAMA_HOST=0.0.0.0` there if you want to reach it from the phone.

The app loads the list of models when you connect. Choose a model that can use tools. It has to see pictures too if it should look at the screen. For Claude, Opus 5.6 and Fable 5.2 need an API organization whose data is kept for 30 days.

Keys and sign-ins are kept in the Android Keystore, or in the keyring of your Linux desktop.

::: warning What leaves your phone
Your messages go to the provider of the chosen model, together with the output of every command that the assistant runs and every file it reads. Ask the owner of the PC before you use it there. With your own server, everything stays with you.
:::

## Change the model

The button below the message shows which model answers. Choose it to pick another one, also in the middle of a chat. The new model then gets the whole chat, even if another provider answered before. If your server does not list a model, search for its name and choose “Use”.

## Speak instead of typing

On Android, the button of the message field is a microphone while the field is empty. Tap it and say what you want.

- You see the words while you speak.
- When you stop speaking, the message is sent after two seconds. In that time, tap the text to change it first, or “Cancel” to throw it away. The button sends it at once.
- “Automatic” listens for the languages that are set on the phone. To speak another one, tap the language button and choose it.

The app uses the speech recognition of Android, so Android decides whether your voice is handled on the phone or sent to its speech service. The app itself does not record or keep any sound. Android asks for the permission “Microphone” the first time.

There is no microphone button in the apps for Linux and Windows yet.

## Chats

The app keeps your chats.

<Screenshot name="phone-chats" alt="The list of chats in the app, by day, each with the PC it was about" is-phone />

On the phone, the current chat is above the message line of the first page: tap it to go back to it. The button with the speech bubble shows them by day, and you can search for a title, a PC or something that you wrote. The three dots rename or delete a chat.

You can go on with an old chat, also on another PC. The assistant is then told how much time has passed and which PC is connected, so that it looks again instead of trusting old results. If something went wrong, “Try again” repeats the last request.

A chat holds what the assistant read on the PC, pictures of the screen included. The files are only on your device and no other user can read them, but they are not encrypted. In the settings you can turn off “Keep chats” or delete all of them.

## What the assistant may do

- Every command appears in the chat and in the window on the PC.
- It cannot answer the question of Windows for administrator rights. It asks you or the person at the PC.
- It can start the agent on a PC with a desktop. It cannot sign in on a [text console](/guide/bare-linux). Only you can do that in the app, and the assistant does not see the password.
- It cannot see the screen until you turn on “Let the assistant see the screen and use the pointer” in the settings. Everything that is visible on the screen then goes to the provider. The setting applies from the next new chat. A chat holds at most 100 pictures.

## In the rescue system

The assistant knows the tools of the [rescue system](/guide/rescue) too: the checks, the crashes of Windows, copying files, recovering lost files, cloning a disk and the repair of a Linux. It is told to show you the plan and ask you before a repair, a clone or putting back a lost volume, because they write to a disk. If a network share needs a password, open it in the app or on the screen of the PC yourself. The assistant does not see the password, but it can use the open share. It can start the stress test after asking you. It is told never to erase a disk: it can show you the plan, and you confirm it yourself.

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
