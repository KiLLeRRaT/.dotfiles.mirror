# keyring-unlock

Unlocks the GNOME login keyring at login using a YubiKey, so no keyring password prompt is needed.

## How it works

1. `~/.xsession` runs `~/.local/bin/keyring-unlock` (a symlink to `scripts/keyring-unlock`) just
   before `exec i3`.
2. `keyring-unlock` runs `gnome-keyring-daemon --start`, which reuses the daemon that the systemd
   user socket has already started.
3. It asks the YubiKey for an HMAC-SHA1 challenge-response: `ykchalresp -2 gnome-keyring` (slot 2).
   The 40-hex-char response **is** the login keyring password. The response is retried for ~5s,
   because right after login the YubiKey can report "USB error: No such device" until logind has
   applied the uaccess ACL to it.
4. It pipes the response into `keyring-control-unlock`, which sends it to the running daemon over
   its control socket (`$GNOME_KEYRING_CONTROL/control`, else `$XDG_RUNTIME_DIR/keyring/control`).
   This is the same unlock operation `pam_gnome_keyring` uses.

The YubiKey response is never written to the log. Without a YubiKey the keyring stays locked and
you get the normal password prompt.

## Why not the obvious approaches

- **`gnome-keyring-daemon --unlock`**: it never contacts the running daemon. It starts a second
  one, which exits with "another secret service is running" (still exit 0), and the real daemon
  stays locked.
- **Kill the daemon and start `--login`**: systemd socket activation and D-Bus restart a daemon
  within milliseconds, so the replacement loses the race.

## Setting up another machine

1. Install `yubikey-personalization` (for `ykchalresp`), `python3` and `gnome-keyring`.
2. `ln -s ~/.dotfiles/scripts/keyring-unlock ~/.local/bin/keyring-unlock`
3. Run `~/.local/bin/keyring-unlock` at session start, after `DISPLAY` is set and before apps
   start (for example in `~/.xsession` with LightDM).
4. In Seahorse, set the "Login" keyring password to the output of `ykchalresp -2 gnome-keyring`.

## Troubleshooting

- Log: `/tmp/keyring-unlock.log`. Look for `helper exit status 0`. The helper exits 0 when it
  unlocks, 1 for a wrong password, and 2 for any other error.
- Is it locked?
  `busctl --user get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection Locked`
- Manual test: `ykchalresp -2 gnome-keyring | ~/.dotfiles/scripts/keyring-control-unlock; echo $?`
- A prompt that flashes briefly at login is normal: an app asked for a secret before the YubiKey
  answered, and the prompt closes once the keyring is unlocked.
