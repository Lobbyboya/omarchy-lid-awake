# Lid Awake for Omarchy

A smart, minimal bar toggle widget for [Omarchy](https://omarchy.org) that keeps your laptop awake when you close the lid — with **Bluetooth audio auto-awake**, **Battery Guard**, and an **auto-off timer**.

Built for keeping background agents running and Bluetooth audio playing with the lid shut, without ever forgetting it on and draining your battery in a backpack.

## Features

- **One-click bar toggle (left click):** works just like Caffeine, instantly inhibiting or restoring `handle-lid-switch` suspend.
- **Smart rules card (right click):** native Omarchy `PopupCard` showing the active reason, timer presets, and persistent smart rules.
- **Bluetooth audio auto-awake:** 100% reactive via PipeWire (`bluez_output.*`) and MPRIS — automatically holds the lid inhibitor while media plays over Bluetooth, with a 5-second pause debounce so skipping tracks doesn't bounce the inhibitor.
- **Battery Guard:** 100% reactive via UPower — automatically releases the inhibitor and sends a desktop notification if the laptop is discharging at or below your chosen threshold (`15%`, `20%`, or `30%`).
- **Auto-off timer:** quick presets (`∞`, `30m`, `1h`, `2h`) with a live countdown in the card and tooltip, plus a notification when the timer ends.
- **Zero root & zero idle polling:** uses a transient user systemd unit (`lobbyboy-lid-awake.service`) with `systemd-inhibit --what=handle-lid-switch --mode=block` bound to `graphical-session.target`. No `sudo` or `pkexec` is required, and `/etc/systemd/logind.conf` is never modified.
- **Multi-monitor safe & localized:** syncs across bar surfaces, ships with English and Brazilian Portuguese (`en`, `pt-BR`), and runs zero background timers while idle.

## Install

```bash
omarchy plugin add https://github.com/Lobbyboya/omarchy-lid-awake.git --enable
```

To place it in the left-of-center bar section (`centerBegin`):

```bash
omarchy bar move lobbyboy.lid-awake --section centerBegin
```

## Usage

- **Left click** the laptop icon (`󰛧` dimmed / `󰌢` highlighted) to toggle lid-awake on or off immediately.
- **Right click** the icon to open the smart rules & timer card.
- **IPC / Keybindings:**
  ```bash
  omarchy-shell lobbyboy.lid-awake toggle
  omarchy-shell lobbyboy.lid-awake enable
  omarchy-shell lobbyboy.lid-awake disable
  omarchy-shell lobbyboy.lid-awake setTimer 60
  omarchy-shell lobbyboy.lid-awake togglePopup
  omarchy-shell lobbyboy.lid-awake status
  ```

## How it works

- When active, the widget starts a transient user service (`lobbyboy-lid-awake.service`) running `systemd-inhibit --no-ask-password --what=handle-lid-switch --mode=block sleep infinity`.
- When you close the lid while active, Omarchy still locks the screen normally while your agents and Bluetooth audio continue running.
- Preferences are stored locally at `~/.local/state/omarchy/lid-awake.json`.

## Dependencies

- Omarchy with Quickshell (`omarchy-shell`, `Mpris`, `Pipewire`, `UPower`)
- `systemd` (`systemd-run`, `systemd-inhibit`, `systemctl --user`)
- `omarchy-notification-send` (ships with Omarchy)
- A Nerd Font (ships with Omarchy) for the `md-laptop` / `md-laptop_off` glyphs

No `sudo` or `pkexec` is required, and the plugin makes no network requests.

## Remove

```bash
omarchy plugin remove lobbyboy.lid-awake
```

## License

MIT — see [LICENSE](LICENSE).
