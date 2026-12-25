# Actions

An action is a list of steps that you start with one tap. It can ask questions first, run scripts on the PC, press keys and wait for you.

<Screenshot name="desktop-actions" alt="The list of actions in the app on Linux" />

## Included

| Action | System |
|---|---|
| Fix printing | Windows |
| Install Microsoft Office | Windows |
| Install programs | Windows |
| Remove preinstalled apps | Windows |
| Remove Microsoft Edge | Windows |
| Rename the PC | Windows |
| Repair Windows files | Windows |
| Show the network addresses | Windows |
| Install Linux updates | Linux |

Their files are in <Source path="app/assets/actions" />. They are good examples to start from.

## Add your own

Choose “Add” on the page “Actions”:

- **From a link**: the address of a file, or of a GitHub repository. Only `https` works.
- **From a file**
- **Write or paste one**

Adding an action does not run it. The app opens it with all its steps, and warns about those that are often used for harm. Examples are a script that turns off protection, runs downloaded code, reads passwords or hides its window. The warnings do not find everything. Look at the steps, and only run actions that you understand.

## Format

Actions are YAML files.

```yaml
name: Install a program
description: Shown below the name.
system: windows
admin: true
inputs:
  - id: program
    label: Which one?
    type: select
    options: {7zip.7zip: 7-Zip, VideoLAN.VLC: VLC}
steps:
  - name: Install it
    run: winget install --id $program --exact
    timeout: 20
  - ask:
      - {id: again, label: Restart now, type: checkbox, required: false}
  - pause: Close all programs on the PC.
    when: again
  - run: Restart-Computer
    when: again
```

| Key | Meaning |
|---|---|
| `name` | Name in the list |
| `description` | Text below the name |
| `author` | Who wrote it |
| `system` | `windows` or `linux`. Without it, the action works on both. |
| `admin` | `true` if the agent must have administrator rights |
| `inputs` | Questions before the first step |
| `steps` | What is done, in this order |

An unknown key is an error. So you notice when you have mistyped one.

### Questions

| Key | Meaning |
|---|---|
| `id` | Name of the variable. It starts with a small letter. Names that a shell uses itself, such as `home`, `input` or `args`, are not allowed. |
| `label` | The question |
| `type` | `text`, `number`, `checkbox`, `select` or `multiselect` |
| `hint` | A line below it |
| `options` | For `select` and `multiselect`: a list, or `value: label`. `{from: name}` takes the lines that an earlier step has saved. |
| `default` | The answer to begin with |
| `required` | `false` if it may stay empty |
| `when` | Only ask under a condition |

### Steps

Each step does exactly one of these things. All can have a `name` and a `when`.

**`run`** runs a script with the agent. The shell is PowerShell on Windows and `sh` on Linux.

| Key | Meaning |
|---|---|
| `shell` | `powershell`, `cmd`, `pwsh`, `bash` or `sh` |
| `save` | Keeps the output in a variable |
| `timeout` | Minutes until the script is stopped, 1 to 60. Without it, 10. |
| `may_fail` | `true` goes on after an error |

**`type`** presses keys with the dongle. It works without the agent.

```yaml
- type:
    - keys: win+r
    - delay: 500
    - text: "ping {{host}}"
    - keys: enter
```

`delay` counts in milliseconds. Keys are the letters, the digits, `f1` to `f12`, `ctrl`, `shift`, `alt`, `altgr`, `win`, `enter`, `esc`, `tab`, `space`, `backspace`, `delete`, `insert`, `home`, `end`, `pageup`, `pagedown`, `up`, `down`, `left`, `right`, `menu`, `printscreen`, `capslock`, `numlock`, `scrolllock` and `pause`.

**`ask`** asks more questions in the middle of the action.

**`pause`** shows a text and waits until you go on.

### Variables

In a script, the answer to `id: program` is the variable `$program`. It keeps its quotes, so an answer never becomes a command. Several answers are an array in PowerShell and lines of text in `sh`. `cmd` gets no variables. In typed text, write <code v-pre>{{program}}</code>.

### Conditions

| `when` | Applies if |
|---|---|
| `name` | it is ticked or not empty |
| `not name` | it is not |
| `name == value` | it is this value |
| `name != value` | it is another one |
| `name has value` | this value is among those chosen |

## DuckyScript

You can add scripts for the USB Rubber Ducky and the Flipper Zero. The app converts them into an action:

- `STRING`, `STRINGLN`, `DELAY`, `DEFAULT_DELAY`, `REPEAT` and keys become `type` steps.
- `DEFINE` becomes a question.
- `REM` gives the next step its name.
- A line that cannot be converted becomes a pause that shows it. So do the `WAIT_FOR_…` commands.
- `ATTACKMODE`, `LED` and similar lines are left out.

Scripts with `IF`, `WHILE`, `FUNCTION`, variables or extensions are refused. Where Windows or `sudo` asks for administrator rights, the action waits for the person at the PC, even if the script would have answered.
