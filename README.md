# Lid Awake for Omarchy

A minimal bar toggle widget for [Omarchy](https://omarchy.org) that prevents your laptop from suspending when you close the lid — handy for keeping background agents running or Bluetooth audio playing with the lid shut.

## How it works

- **Inactive (`󰛧`, dimmed):** normal Omarchy / `systemd-logind` lid behavior (closing the lid on battery suspends the laptop).
- **Active (`󰌢`, highlighted):** starts a transient user systemd unit (`lobbyboy-lid-awake.service`) holding a `systemd-inhibit --what=handle-lid-switch --mode=block` lock. No `sudo` and no changes to `/etc/systemd/logind.conf` are required.
- When you close the lid with the toggle enabled, your session still locks normally via Omarchy while processes and Bluetooth audio keep running.
- Bound with `PartOf=graphical-session.target`, so logging out automatically releases the inhibitor.

## Install

```bash
omarchy plugin add https://github.com/Lobbyboya/omarchy-lid-awake.git --enable
```

To place it in the left-of-center bar section (`centerBegin`):

```bash
omarchy bar move lobbyboy.lid-awake --section centerBegin
```

## Usage

- **Left click** the laptop icon in the bar to toggle lid-suspend inhibition on or off.
- **IPC / Keybindings:**
  ```bash
  omarchy-shell lobbyboy.lid-awake toggle
  omarchy-shell lobbyboy.lid-awake enable
  omarchy-shell lobbyboy.lid-awake disable
  ```

## Dependencies

- Omarchy with Quickshell (`omarchy-shell`)
- `systemd` (`systemd-run`, `systemd-inhibit`, `systemctl --user`)
- A Nerd Font (ships with Omarchy) for the `md-laptop` / `md-laptop_off` glyphs

No root privileges, no background polling timers, and no network access.

## Remove

```bash
omarchy plugin remove lobbyboy.lid-awake
```

## License

MIT — see [LICENSE](LICENSE).
