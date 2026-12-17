# Scope

What Ink does, as the owner picked it on 2026-11-30, one feature at a time. Anything not listed is
out until the owner asks for it.

## The stroke

| Feature | Picked |
| --- | --- |
| Edges | All three: top, the left rail, the bottom dock, with the moves between them |
| Workspaces | Beads only for workspaces with windows, the active one and urgent ones (model B, 2026-12-01), plus a ⊕ to the lowest-numbered empty workspace. Pointing at the beads unfolds every workspace, named, to click any; the wheel steps through all. A bead's drop shows its windows' apps: click to focus, drag onto another bead or the ⊕ to move the window |
| Screens | One screen; a setting chooses which |
| Apps | Not on the stroke (2026-12-01): running apps show in their workspace's drop; the launcher launches |
| Tray | One mark on the stroke (vermilion when an item asks for attention) opening a card of the items, their menus as ink popups (2026-12-01) |
| Keyboard | Layout and Caps Lock |
| Privacy | Marks while the camera, microphone or screen sharing is in use; a click on the microphone mark mutes it (struck through), again unmutes |
| Updates | A count, a card listing them, install from the card |
| Weather | On the stroke (a city the owner sets; no IP lookup) |
| Recording | A mark while recording |
| Tooltips | A small ink drip naming what is under the pointer (asked for 2026-11-30) |

## Cards and popups

| Feature | Picked |
| --- | --- |
| Launcher | Full featured; learn from the owner's current launcher logic (`~/.config/mantle/modules/global/launcher*.lua`) |
| Notifications | Full: a stack, actions, inline reply, history, do-not-disturb, per-app mute |
| OSD | Volume, brightness, keyboard layout |
| Media | A card with cover art (fetched with curl) |
| Wi-Fi | Full: list, join with a password, forget, on/off, VPN |
| Bluetooth | Full: on/off, connect, scan, pair with PIN prompts |
| Audio | Full: mute, output and mic choice by port (speakers or headphones, internal or headset mic), mic volume, per-app volume |
| Quick settings | Brightness, airplane mode, keyboard backlight, dark mode (sets the system's colour scheme, as the default config did; asked for 2026-12-01) |
| System stats | A card |
| Phone | KDE Connect card |
| Calendar | A month card from the clock, Sunday first: today ringed, the picked day underlined; ‹ ›, the wheel and Page Up/Down change the month, arrows move the day, Home goes to today |
| Screenshots and recording | Screen or region; a recording toggle |

## Session

| Feature | Picked |
| --- | --- |
| Lock screen | Full: clock, date, password field, feedback, locks before suspend. Tested live with the owner only |
| Idle | Dim, lock, suspend, and a keep-awake switch |
| Polkit | An ink password prompt |
| Power menu | Lock, log out, suspend, reboot, power off, from a power mark at the end of the stroke (and a right click on the clock). Log out, reboot and power off count down 10 s with Confirm and Cancel; a restart due after updates shows on the mark and the card, and the updates card's line opens its countdown (2026-12-03) |

## Look

| Feature | Picked |
| --- | --- |
| Night paper | Follows the system's dark mode; plain fades under reduced motion |
| Background | A chosen wallpaper redrawn as ink on paper by a shader |
| Settings | An ink settings window beside `settings.lua` (saving the file still works) |

## Out

Clipboard history, night light, a login screen, power profiles.
