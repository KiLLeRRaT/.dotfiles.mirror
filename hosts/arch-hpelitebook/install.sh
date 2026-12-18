#!/bin/bash
#
# Apply the arch-hpelitebook root-owned files (the host's etc/ and usr/ trees).
# Safe to re-run after a host rebuild.
#
# Usage (from anywhere):
#   ./hosts/arch-hpelitebook/install.sh
#
# What it installs, and why:
#   - /etc/modules-load.d/ec_sys.conf         load ec_sys at boot (EC RAM in debugfs)
#   - /usr/local/bin/battery-ec-reader        reads battery time-to-empty from the EC
#   - /etc/systemd/system/battery-ec.service  runs the reader as root, writes /run/battery-ec
# The firmware hides the discharge rate from the kernel, so i3's
# battery-estimate.sh uses /run/battery-ec/time-to-empty-min (discharging) and
# /run/battery-ec/time-to-full-min (charging) instead. The reader also
# publishes /run/battery-ec/rate-ma.
#
# Not handled here: the brightness keys (set-brightness.sh) need brightnessctl,
# installed with pacman. It goes through systemd-logind, so no udev rule is needed.

set -e

HOST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

green() { echo -e "\033[32m$*\033[0m"; }

green " ----------------------------------------"
green " Install battery-ec"
green " ----------------------------------------"

sudo -v

sudo install -Dm644 "$HOST_DIR/etc/modules-load.d/ec_sys.conf" /etc/modules-load.d/ec_sys.conf
sudo install -Dm755 "$HOST_DIR/usr/local/bin/battery-ec-reader" /usr/local/bin/battery-ec-reader
sudo install -Dm644 "$HOST_DIR/etc/systemd/system/battery-ec.service" /etc/systemd/system/battery-ec.service

sudo systemctl daemon-reload
sudo systemctl enable --now battery-ec.service
# enable --now does nothing to an already running unit; pick up a changed reader
sudo systemctl restart battery-ec.service

green " ----------------------------------------"
green " Status"
green " ----------------------------------------"

sleep 2
systemctl --no-pager status battery-ec.service || true
cat /run/battery-ec/time-to-empty-min
