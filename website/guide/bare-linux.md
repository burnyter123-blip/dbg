# Linux without a desktop

Choose “Bare Linux” in the app for a server or a PC that only shows text. It also helps when a desktop does not react to the start command. The dongle then signs in on a text console of the PC. A desktop keeps running behind it.

You need the user name and password of somebody who may use `sudo` or `doas`, or those of root. The agent always runs with administrator rights here.

You must see the screen of the PC, because the app asks you what it shows.

## Start

1. Choose “Bare Linux” as the system, then “Sign in on a console”.
2. Choose the keyboard layout and open **console 6**. Linux usually keeps this one free for a login. The dongle presses Ctrl+Alt+F6 and types the four characters `"y+|`. They come out differently when the PC has another layout.
3. Look at the last line on the PC and tap the same answer in the app.
4. Enter the user name and the password. The dongle types both, and then the command that starts the agent.
5. Most PCs now ask for the password a second time, because `sudo` wants it. Only if the PC shows this question, tap “The PC asks for the password again”.

### What the three characters show

<Screenshot name="phone-console" alt="The app asks what the last line on the PC ends with" is-phone />

| The PC shows | It means |
|---|---|
| `login: "y+\|` | Everything is right. Go on. |
| `login:` and anything else, a space in between counts too | The PC has another keyboard layout. Choose it, and the app looks again. |
| No `login:` | Somebody may be signed in there, and a password would be readable. The app opens the next console. |
| The same picture as before | This console does not exist. The app tries the next one. |

Do not skip this look. It keeps the password from being typed in a place where others can read it.

## Back to the desktop

If the PC has a desktop, it is still there. The app has buttons for **Ctrl+Alt+F1**, **F2** and **F7**. It is behind one of them, and which one depends on the system. You can also press these keys on the keyboard of the PC.

## At the end

The agent stays visible on its console. It ends when you press Ctrl+C there, or when the dongle is unplugged. The PC then closes the drive, removes the directory `/run/rdbg` that it was opened in, and signs out.

If the start fails, the error stays on the screen for 20 seconds before the PC signs out.

## If it does not work

| The PC shows | What to do |
|---|---|
| “Login incorrect” | The user name or the password is wrong. Open the console again. |
| “not in the sudoers file” or “not permitted” | This user may not do it. Sign in as another one, or as root. |
| A question for the password of root | There is no `sudo`. Sign in as root. |
| “Can’t find LABEL=RDBG” | The PC does not see the drive. Check that rescue mode is off, and plug the dongle in again. |

A password with characters that the keyboard layout does not have cannot be typed. [Security](/guide/security#the-password-of-a-console) explains where the password goes.
