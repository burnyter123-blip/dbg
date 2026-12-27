# Network for the PC

The dongle can join a Wi-Fi and pass it on to the PC as a network card on the USB cable. This helps with a PC that has no working network yet, for example after a fresh installation without drivers for its own card.

It is off again after the dongle was unplugged.

## Turn it on

1. Open “Network” in the menu of the app.
2. Turn on “Give the PC a network” and confirm. The PC now has a new network card, still without internet. A running agent pauses for a few seconds.
3. Choose a Wi-Fi from the list. A lock marks one with a password. If the Wi-Fi hides its name, choose “Other network” and type the name exactly.
4. Enter the password. The app says when the dongle is in the Wi-Fi, or why not.

The dongle keeps up to four Wi-Fi networks and joins them by itself the next time. To remove one, choose it in the list and then “Forget”. Holding the button of the dongle for ten seconds removes all of them, and all paired devices too.

The app still talks to the dongle over Bluetooth only. The dongle offers nothing in the Wi-Fi.

## Addresses for the PC

The dongle and the PC form a small network of their own. You can change it under “Change the addresses”, and the dongle keeps the settings:

| Setting | Usual value | What it is for |
|---|---|---|
| Address of the dongle | `10.87.162.1` | The gateway of the PC. Change it when the PC expects a certain network, or when the Wi-Fi uses the same addresses. |
| Length of the network part | `24` | How large the network is. 24 is the usual `255.255.255.0`. From 8 to 30. |
| Give the PC an address | On | The dongle hands out an address (DHCP). Turn it off for a PC with a fixed address, and set address, gateway and name server there by hand. |
| Name server (DNS) | Empty | Which name server the PC is told. Empty passes on the one of the Wi-Fi. |

::: warning The agent needs the usual address
While the network is on, the agent reaches the dongle at `10.87.162.1`, port 4007. With another address, no agent can connect until you turn the network off. Keyboard, mouse and the drive still work.
:::

For example, a server is set to the fixed address `192.168.50.10` with the gateway `192.168.50.1`. Set the address of the dongle to `192.168.50.1`, the length to `24`, and turn “Give the PC an address” off.

## Limits

- Windows 10 has no driver for the card. Windows 11 and Linux do.
- The dongle joins only 2.4 GHz Wi-Fi, and none with a sign-in page or a user name (hotels, WPA Enterprise).
- The USB port of the dongle carries about 1 MB per second.
- Other devices in the Wi-Fi do not reach the PC.
- There is no IPv6.
- To use the hotspot of your phone, turn it on yourself and enter its password once. Android does not let apps do this.

## The password on the dongle

The dongle stores the passwords of its Wi-Fi networks in its own memory, not encrypted. Somebody who has the dongle and the tools to read its chip can read them.

Do not save the password of a Wi-Fi that others must not get into on a dongle that you might lose. Use a guest Wi-Fi or the hotspot of your phone.
