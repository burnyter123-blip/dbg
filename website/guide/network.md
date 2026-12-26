# Network for the PC

The dongle can give the PC a network. It joins a Wi-Fi itself and shows up at the PC as a network card on the USB cable. This helps with a PC that has no working network yet, for example after a fresh installation without drivers for its own card.

It is off until you turn it on, and it is off again after the dongle was unplugged.

## What changes while it is on

- **The agent talks to the dongle over this network.** The chip of the dongle cannot be a network card and a serial port at the same time, so the agent reaches the dongle at `10.87.162.1`, port 4007, over the cable. A running agent pauses for a few seconds while the PC sets the card up, then goes on. This needs the address of the dongle left as it is: with another address under “Change the addresses”, no agent can connect while the network is on. Keyboard, mouse and the drive stay.
- **The app still talks to the dongle over Bluetooth only.** The Wi-Fi is for the PC. The dongle offers nothing in the Wi-Fi, and the password of the Wi-Fi goes to it over Bluetooth.
- **The display of the dongle shows it.**

## Turn it on

1. Open “Network” in the menu of the app.
2. Turn on “Give the PC a network” and confirm. The PC now has a new network card, still without internet.
3. Choose a Wi-Fi from the list. It shows what the dongle sees, the strongest first. A lock marks a Wi-Fi with a password.
4. Enter the password. The app says when the dongle is in the Wi-Fi, or why not.

For a Wi-Fi that hides its name, choose “Other network” and type the name exactly.

The dongle keeps the Wi-Fi and joins it by itself the next time you turn the network on. It keeps up to four. To make it forget one, choose it in the list and then “Forget”. Holding the button of the dongle for ten seconds, which removes all paired devices, also removes all saved Wi-Fi networks.

## Addresses for the PC

The dongle and the PC form a small network of their own, and the dongle passes the traffic of the PC on into the Wi-Fi (NAT). You can change it under “Change the addresses”:

| Setting | Usual value | What it is for |
|---|---|---|
| Address of the dongle | `10.87.162.1` | The gateway of the PC. Change it when the PC expects a certain network, or when the Wi-Fi uses the same addresses. |
| Length of the network part | `24` | How large the network is. 24 is the usual `255.255.255.0`. From 8 to 30. |
| Give the PC an address | On | The dongle hands out an address (DHCP). Turn it off for a PC with a fixed address, and set address, gateway and name server there by hand. |
| Name server (DNS) | Empty | Which name server the PC is told. Empty passes on the one of the Wi-Fi. |

These settings stay on the dongle.

**Example:** a server is set to the fixed address `192.168.50.10` with the gateway `192.168.50.1`. Set the address of the dongle to `192.168.50.1`, the length to `24`, and turn “Give the PC an address” off.

## Limits

- **Windows 10 has no driver for the card.** Windows 11 and Linux do.
- **Only 2.4 GHz Wi-Fi.** The chip has no 5 GHz.
- **It is slow.** The USB port of the dongle carries about 1 MB per second.
- **Only outwards.** The PC reaches the Wi-Fi and the internet. Other devices in the Wi-Fi do not reach the PC.
- **No IPv6.**
- **No Wi-Fi with a sign-in page or with a user name** (hotels, WPA Enterprise).
- **Your phone cannot make a hotspot for it with one tap.** Android does not let apps start a hotspot or read its password. Turn the hotspot on yourself and enter its password once.

## The password on the dongle

The dongle stores the passwords of its Wi-Fi networks in its own memory, not encrypted. Somebody who has the dongle and the tools to read its chip can read them. “Forget” deletes one.

Do not save the password of a Wi-Fi that others must not get into on a dongle that you might lose. A guest Wi-Fi or the hotspot of your phone is the better choice.
