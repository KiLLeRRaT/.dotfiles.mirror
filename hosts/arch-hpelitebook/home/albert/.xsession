#!/bin/sh
# Unlock the GNOME login keyring before i3 starts.
#
# /etc/lightdm/Xsession sources this after the xinitrc.d scripts (which import
# DISPLAY/XAUTHORITY) and immediately before `exec i3`. i3 launches the
# browsers and keyring-unlock simultaneously, so running the unlock from i3
# always races them. Doing it here means the daemon is up and unlocked before
# any client exists. See ~/.dotfiles/scripts/keyring-unlock.md.
~/.local/bin/keyring-unlock
