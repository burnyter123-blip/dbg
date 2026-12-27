# Actions

An action is a list of steps that you start with one tap. It can ask questions, run scripts on the PC, press keys, show what it found, ask the assistant and wait for you.

<Screenshot name="desktop-actions" alt="The list of actions in the app on Linux" />

While a PC is connected whose system is known, actions for another system are hidden. “Show all systems” below the list brings them back. Files that cannot be read are under “Cannot be read”, with the reason.

Open an action to see every step before you run it. A step that fails waits for you: “Try again” or “Skip”.

## Safety

Adding an action or a source does not run anything. The app warns about steps that are often used for harm, such as a script that turns off protection, runs downloaded code, reads passwords or sends data away. The warnings do not find everything. Look at the steps, and only run actions that you understand, also after a source has changed.

## The actions of rdbg

The app comes without actions. rdbg offers these as a [source](#sources). To get them, choose “Add the actions of rdbg” in the empty list or on the page “Sources”.

| Action | Category | System |
|---|---|---|
| Explain recent errors | Repair | Windows |
| Fix printing | Printing | Windows |
| Install Linux updates | Updates | Linux |
| Install Microsoft Office | Software | Windows |
| Install programs | Software | Windows |
| Remove Microsoft Edge | Cleanup | Windows |
| Remove preinstalled apps | Cleanup | Windows |
| Rename the PC | System | Windows |
| Repair Windows files | Repair | Windows |
| Show the network addresses | Network | Windows |

Their files are in <Source path="actions" />. They are good examples to start from.

## Add your own

Choose “Add” on the page “Actions”:

- “From a link” takes the address of a file, or of a repository or a folder on GitHub, GitLab or Forgejo. Only `https` works. For a folder, you choose between “Add as a source” and “Copy single files”.
- “From a file” takes a file on your device.
- “From a source” opens the page “Sources”.
- “Write or paste one” opens the editor with a small example.

The editor shows the action as a form or as text. The text is the YAML file described under [Format](#format). You can also paste [DuckyScript](#duckyscript) there. A change in the form writes the text anew, without its comments. The author can only be changed in the text.

To change one of your own actions later, choose “Edit” in its menu “More”.

## Sources

A source is a place on the internet with actions, for example a repository that your team shares.

### Add a source

Choose “Sources” on the page “Actions”, then “Add”. Enter the address of one of these:

- a repository or a folder of it on GitHub, GitLab, Forgejo or Gitea, also on your own server for the last three
- a web folder with an `index.yaml`

The address must begin with `https://`, and the place must be readable without signing in. The address of a branch or a folder works as the website shows it, such as `https://github.com/example/actions/tree/main/windows`.

### Use a source

- Actions from a source cannot be changed. “Copy to change” in the menu “More” makes a copy of your own, which does not follow the source any more.
- The actions change only when you ask for it. “Check for changes” shows what is new, changed and removed. Nothing is replaced before you choose “Replace”.
- “Remove” removes the source and its actions from this device. Copies that you made stay.

### Make a source

Put the action files into a git repository. They can be in folders.

```
actions/
  printing/
    fix-printing.yaml
  network/
    show-addresses.yaml
  README.md
```

The app takes every file that ends in `.yaml`, except in folders whose name begins with a dot.

A web folder needs a file `index.yaml` that names the actions:

```yaml
actions:
  - printing/fix-printing.yaml
  - network/show-addresses.yaml
name: Our actions
```

`name` is optional. The paths are relative to the folder of the `index.yaml`. A path with `..` is refused.

A source can have up to 200 actions. One file can have 512 KB, all together 16 MB.

## Format

Actions are YAML files.

```yaml
name: Install a program
description: Shown below the name.
icon: package-plus
category: Software
systems: [windows]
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
      - {id: again, label: Restart the PC?, type: confirm, yes: Restart, no: Later}
  - pause: Close all programs on the PC.
    when: again
  - run: Restart-Computer
    when: again
```

| Key | Meaning |
|---|---|
| `name` | Name in the list. It is required. |
| `description` | Text below the name |
| `icon` | Name of an icon |
| `category` | Any text. Actions with the same category form a group in the list. |
| `author` | Who wrote it |
| `systems` | A list of `windows` and `linux`. Without it, the action works on both. |
| `admin` | `true` if the agent must have administrator rights |
| `inputs` | Questions before the first step |
| `steps` | What is done, in this order. It is required. |

An unknown key is an error. The earlier key `system` is refused: write `systems: [windows]`.

The icons are those that the icon chooser of the form lists, with their names from [Lucide](https://lucide.dev/icons/), such as `printer` or `refresh-cw`. Without a known icon, the category decides: `accounts`, `cleanup`, `information`, `install`, `keystrokes`, `network`, `printing`, `repair`, `security`, `software`, `system` and `updates` have one.

### Questions

Questions are in `inputs`, or in an `ask` step.

| Key | Meaning |
|---|---|
| `id` | Name of the variable. Letters, digits and `_`, beginning with a small letter. Names that a shell uses itself are not allowed: `args`, `error`, `event`, `false`, `home`, `host`, `input`, `item`, `matches`, `null`, `pid`, `profile`, `pwd`, `sender`, `this` and `true`. |
| `label` | The question |
| `type` | The kind of answer. Without it, `text`. |
| `hint` | A line below it |
| `options` | For `select`, `multiselect` and `table` |
| `columns` | For `table`: the fields to show. Without it, all. |
| `yes`, `no` | For `confirm`: the texts of the two buttons |
| `default` | The answer to begin with |
| `required` | `false` if it may stay empty |
| `when` | Only ask under a condition |

| `type` | Answer |
|---|---|
| `text` | One line of text |
| `multiline` | Several lines of text |
| `number` | A number |
| `checkbox` | A tick box |
| `confirm` | Yes or no, as two buttons |
| `select` | One of a list |
| `multiselect` | Several of a list |
| `table` | Several rows of a table |
| `password` | Text that is not shown |
| `file` | A file on your device. The app copies it to the temporary folder of the PC, and the variable holds its path there. This needs the agent. |

`password` and `file` cannot have a `default`.

Options are a list, or `value: label` pairs. They can also come from what an earlier step has saved:

| `options` | Takes |
|---|---|
| `{from: name}` | A saved list: each entry is an option. Saved text: each line is one, and `value\|label` gives it a label. |
| `{from: name, value: field, label: field}` | A saved list of records. `value` names the field for the variable, `label` the field to show. Without `label`, the value is shown. |

A `table` needs records and `value`. It shows the `columns` and takes no `label`. If the saved list is empty, the question says “Nothing was found.” and you can continue without a choice.

### Steps

Each step does exactly one of the following. All can have a `name` and a `when`.

**`run`** runs a script with the agent. The shell is PowerShell on Windows and `bash` on Linux.

| Key | Meaning |
|---|---|
| `shell` | `powershell`, `cmd`, `pwsh`, `bash` or `sh` |
| `save` | Keeps the output in a variable |
| `as` | How the saved output is read: `text`, `lines`, `json` or `table`. Without it, `text`. |
| `each` | Name of a saved list. The script runs once for each entry, which is in `$item`. |
| `timeout` | Minutes until the script is stopped, 1 to 60. Without it, 10. |
| `may_fail` | `true` goes on after an error |

| `as` | The variable becomes |
|---|---|
| `text` | The output as it is |
| `lines` | A list with one entry for each line that is not empty |
| `json` | A list of records from a JSON list of objects, or a list of text from a JSON list of plain values. One object counts as a list with one record. No output is an empty list. |
| `table` | A list of records from CSV. The first line names the fields. |

A record is a set of named texts, such as a row with `Name` and `Version`. Output that cannot be read as asked makes the step fail.

With `each`, the step is skipped if the list is empty. `save` then keeps a list with the output of every run, and `as` is not allowed. `each` does not work with `cmd`. If one run fails, “Try again” goes on from that entry.

**`type`** presses keys with the dongle. It works without the agent.

```yaml
- type:
    - keys: win+r
    - delay: 500
    - text: "ping {{address}}"
    - keys: enter
```

`delay` counts in milliseconds. Keys are the letters, the digits, `f1` to `f12`, `ctrl`, `shift`, `alt`, `altgr`, `win`, `enter`, `esc`, `tab`, `space`, `backspace`, `delete`, `insert`, `home`, `end`, `pageup`, `pagedown`, `up`, `down`, `left`, `right`, `menu`, `printscreen`, `capslock`, `numlock`, `scrolllock` and `pause`. A combination has one key besides `ctrl`, `shift`, `alt`, `altgr` and `win`.

**`ask`** asks more questions in the middle of the action. `text` puts a text above them.

```yaml
- text: Only what is installed is listed.
  ask:
    - id: apps
      label: Remove
      type: table
      options: {from: installed, value: Package}
      columns: [App, Version]
```

**`show`** shows a result and goes on. It takes a text, a saved list or a saved list of records.

```yaml
- show: "The PC is called {{pc}}."
- show: {list: removed}
- show: {table: installed, columns: [App, Version]}
```

**`ai`** asks the [assistant](/guide/assistant) a question. It only answers with text and cannot run anything. The question is sent to the provider that is set for the assistant.

| Key | Meaning |
|---|---|
| `save` | Keeps the answer in a variable |
| `as` | As for `run`. The assistant is told to answer in this form. |
| `choose` | A list of answers. The assistant must give exactly one of them. Not together with `as`. |

```yaml
- ai: "Is this a problem of the hardware or of the software? {{events}}"
  choose: [hardware, software]
  save: kind
```

**`pause`** shows a text and waits until you go on.

### Variables

Every question and every `save` makes a variable. A step that is skipped leaves its variables empty.

In a script, the answer to `id: program` is the variable `$program`. It keeps its quotes, so an answer never becomes a command. A script only gets the variables that it names.

| Value | PowerShell | `bash` and `sh` |
|---|---|---|
| Text, number, choice | Text | Text |
| `checkbox`, `confirm` | `$true` or `$false` | `true` or `false` |
| List | Array | Lines of text |
| Record | Its fields, such as `$item.Name` | JSON text |

`cmd` gets no variables.

In typed text and in the texts of `show`, `pause`, `ask` and `ai`, write <code v-pre>{{program}}</code>. A list becomes its entries with commas between them, a list of records becomes JSON.

A password only goes into scripts and typed text. It is refused in the texts of `show`, `pause`, `ask` and `ai`. Where the output of a script contains it, the app shows dots.

### Conditions

| `when` | Applies if |
|---|---|
| `name` | it is ticked or not empty |
| `not name` | it is not |
| `name is empty` | it is empty, also for a list |
| `name is not empty` | it is not |
| `name == value` | it is this value |
| `name != value` | it is another one |
| `name has value` | this value is among those chosen |

The name must come from a question or a `save` before it.

### Example

```yaml
name: Start failed services again
description: Lists the services that have failed and starts those that you tick.
icon: refresh-cw
category: Repair
systems: [linux]
admin: true
steps:
  - name: Look for failed services
    run: systemctl list-units --type=service --state=failed --plain --no-legend | cut -d' ' -f1
    save: failed
    as: lines
  - name: Nothing to do
    when: failed is empty
    show: No service has failed.
  - name: Choose the services
    when: failed is not empty
    ask:
      - id: chosen
        label: Start again
        type: multiselect
        options: {from: failed}
  - name: Start them
    each: chosen
    save: started
    run: |
      systemctl restart "$item"
      echo "$item is started"
  - name: Result
    when: started is not empty
    show: {list: started}
```

## DuckyScript

The app converts scripts for the USB Rubber Ducky and the Flipper Zero into an action:

- `STRING`, `STRINGLN`, `DELAY`, `DEFAULT_DELAY`, `REPEAT` and keys become `type` steps.
- `DEFINE` becomes a question, with its value as the answer to begin with.
- `REM` gives the next step its name. `REM Title:`, `REM Author:` and `REM Description:` fill these keys of the action.
- A line that cannot be converted becomes a pause that shows it. So do the `WAIT_FOR_…` commands.
- `ATTACKMODE`, `LED` and similar lines are left out.

Scripts with `IF`, `WHILE`, `FUNCTION`, extensions or variables that change are refused. Where Windows or `sudo` asks for administrator rights, the action waits for the person at the PC, even if the script would have answered.
