#!/bin/bash
#
# Install and configure TLP for maximum battery runtime.
# Safe to re-run: it reinstalls the drop-in config and re-applies settings.
#
# Usage (from the repo root or anywhere):
#   ./install/install-tlp.sh [--root DIR]
#   --root DIR   configure a system mounted at DIR instead of / (the Arch installer uses --root /mnt).
#                Packages and services go through arch-chroot. TLP isn't started and no status is
#                shown, TLP starts on the first boot of that system.
#
# Works as root (archiso) or as a user with sudo (installed system).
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

ROOT=/
while [ $# -gt 0 ]; do
	case "$1" in
		--root) ROOT="$2"; shift ;;
		-h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown option: $1"; exit 1 ;;
	esac
	shift
done
# Prefix for paths inside the target: empty for /, so "$PREFIX/etc" never becomes "//etc".
PREFIX=${ROOT%/}
[ -n "$ROOT" ] || ROOT=/

green() { echo -e "\033[32m$*\033[0m"; }
yellow() { echo -e "\033[33m$*\033[0m"; }

# Run as root: directly when already root (archiso), otherwise through sudo.
as_root() {
	if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi
}

# Run inside the target system: plain on /, arch-chroot otherwise.
in_target() {
	if [ -z "$PREFIX" ]; then as_root "$@"; else as_root arch-chroot "$ROOT" "$@"; fi
}

green " ----------------------------------------"
green " Install TLP"
green " ----------------------------------------"

if [ "$(id -u)" -ne 0 ]; then sudo -v; fi

for pkg in laptop-mode-tools power-profiles-daemon tuned tuned-ppd auto-cpufreq; do
	if in_target pacman -Qq "$pkg" &>/dev/null; then
		yellow "Removing $pkg (conflicts with TLP)"
		in_target pacman --noconfirm -Rns "$pkg"
	fi
done

in_target pacman --noconfirm --needed -S tlp powertop

# Hardware video decode (Broadwell and newer use the iHD driver).
if grep -q GenuineIntel /proc/cpuinfo; then
	in_target pacman --noconfirm --needed -S intel-media-driver libva-utils
fi

green " ----------------------------------------"
green " Configure TLP"
green " ----------------------------------------"

for conf in "$DOTFILES_DIR"/tlp/etc/tlp.d/*.conf; do
	echo "Installing $PREFIX/etc/tlp.d/$(basename "$conf")"
	as_root install -Dm644 "$conf" "$PREFIX/etc/tlp.d/$(basename "$conf")"
done

in_target systemctl enable tlp.service
# TLP manages radio state itself; systemd-rfkill would fight it.
in_target systemctl mask systemd-rfkill.service systemd-rfkill.socket

if [ -z "$PREFIX" ]; then
	as_root tlp start
else
	echo "TLP starts on the first boot of the installed system."
fi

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
		echo -n "$HP_BHM_WANTED" | as_root tee "$HP_BHM/current_value" >/dev/null
		echo "Now: $(cat "$HP_BHM/current_value")"
		yellow "Reboot for the new charging mode to take effect."
	fi
else
	echo "Not an HP with hp-bioscfg; skipping."
fi

# TLP isn't running in a chroot, so there is no status to show.
if [ -z "$PREFIX" ]; then
	green " ----------------------------------------"
	green " Status"
	green " ----------------------------------------"

	as_root tlp-stat -s
	as_root tlp-stat --cdiff
	as_root tlp-stat -w
fi
