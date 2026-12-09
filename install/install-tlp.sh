#!/bin/bash
#
# Install and configure TLP for maximum battery runtime.
# Safe to re-run: it reinstalls the drop-in config and re-applies settings.
#
# Usage (from the repo root or anywhere):
#   ./install/install-tlp.sh
#
# What it does:
#   - removes power managers that conflict with TLP (laptop-mode-tools,
#     power-profiles-daemon, tuned, auto-cpufreq)
#   - installs tlp, powertop (diagnostics only; no --auto-tune service, TLP covers it)
#     and the Intel VA-API driver so browsers/mpv decode video on the GPU
#   - copies tlp/etc/tlp.d/*.conf to /etc/tlp.d/
#   - enables tlp.service and masks systemd-rfkill (required by TLP)
#   - HP only: sets BIOS "Battery Health Manager" to charge to 100%

set -e

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

green() { echo -e "\033[32m$*\033[0m"; }
yellow() { echo -e "\033[33m$*\033[0m"; }

green " ----------------------------------------"
green " Install TLP"
green " ----------------------------------------"

sudo -v

for pkg in laptop-mode-tools power-profiles-daemon tuned tuned-ppd auto-cpufreq; do
	if pacman -Qq "$pkg" &>/dev/null; then
		yellow "Removing $pkg (conflicts with TLP)"
		sudo pacman --noconfirm -Rns "$pkg"
	fi
done

sudo pacman --noconfirm --needed -S tlp powertop

# Hardware video decode (Broadwell and newer use the iHD driver).
if grep -q GenuineIntel /proc/cpuinfo; then
	sudo pacman --noconfirm --needed -S intel-media-driver libva-utils
fi

green " ----------------------------------------"
green " Configure TLP"
green " ----------------------------------------"

for conf in "$DOTFILES_DIR"/tlp/etc/tlp.d/*.conf; do
	echo "Installing /etc/tlp.d/$(basename "$conf")"
	sudo install -Dm644 "$conf" "/etc/tlp.d/$(basename "$conf")"
done

sudo systemctl enable tlp.service
# TLP manages radio state itself; systemd-rfkill would fight it.
sudo systemctl mask systemd-rfkill.service systemd-rfkill.socket

sudo tlp start

green " ----------------------------------------"
green " HP BIOS battery charging mode"
green " ----------------------------------------"

# HP EliteBooks cap charging at ~80% when "Maximize my battery health" is set.
# The kernel's hp-bioscfg driver exposes the BIOS setting, so it can be changed
# here. It takes effect after a reboot. This only works when no BIOS admin
# password is set; otherwise change it in F10 setup.
HP_BHM="/sys/class/firmware-attributes/hp-bioscfg/attributes/Battery Health Manager"
HP_BHM_WANTED="Maximize my battery duration"
if [ -d "$HP_BHM" ]; then
	current="$(cat "$HP_BHM/current_value")"
	if [ "$current" == "$HP_BHM_WANTED" ]; then
		echo "Battery Health Manager already set to: $current"
	else
		echo "Battery Health Manager: '$current' -> '$HP_BHM_WANTED'"
		echo -n "$HP_BHM_WANTED" | sudo tee "$HP_BHM/current_value" >/dev/null
		echo "Now: $(cat "$HP_BHM/current_value")"
		yellow "Reboot for the new charging mode to take effect."
	fi
else
	echo "Not an HP with hp-bioscfg; skipping."
fi

green " ----------------------------------------"
green " Status"
green " ----------------------------------------"

sudo tlp-stat -s
sudo tlp-stat --cdiff
sudo tlp-stat -w
