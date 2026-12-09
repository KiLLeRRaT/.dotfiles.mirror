#!/bin/bash

set -e

echo "Run this after running your normal install-arch.sh, this configures laptop specifics"
echo "Continue? [y/N]"
read -n 1 -r response
if [[ ! "$response" =~ ^([yY])$ ]]; then
		exit 1
fi

echo -e "\033[32m ----------------------------------------\033[0m"
echo -e "\033[32m Configure laptop specifics\033[0m"
echo -e "\033[32m ----------------------------------------\033[0m"

# TLP replaces laptop-mode-tools (they conflict)
./install/install-tlp.sh

echo -e "\033[32m ----------------------------------------\033[0m"
echo -e "\033[32m Configure swap and hibernation\033[0m"
echo -e "\033[32m ----------------------------------------\033[0m"

# FROM: https://wiki.archlinux.org/title/Btrfs#Swap_file
sudo mount /dev/mapper/root /mnt
pushd /mnt
sudo btrfs subvolume create @swap

sudo bash -c "cat > /etc/fstab" << EOF
# /dev/mapper/ainstsda2
UUID=$(sudo blkid -s UUID -o value /dev/mapper/root) /swap btrfs rw,relatime,ssd,space_cache,subvolid=$(sudo btrfs subvolume list /mnt | grep @swap | awk '{print $2}'),subvol=@swap 0 0
EOF

sudo mount -a
sudo btrfs filesystem mkswapfile --size 4g --uuid clear /swap/swapfile
sudo swapon /swap/swapfile

sudo bash -c "cat > /etc/fstab" << EOF
/swap/swapfile none swap defaults 0 0
EOF

popd

# Now with swap enabled, continue the guide here:
# https://wiki.archlinux.org/title/Power_management/Suspend_and_hibernate#Hibernation

echo -e "\033[32m ----------------------------------------\033[0m"
echo -e "\033[32m Configure lid close: suspend, then hibernate\033[0m"
echo -e "\033[32m ----------------------------------------\033[0m"

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

sudo install -Dm644 "$DOTFILES_DIR/systemd/etc/systemd/logind.conf.d/10-lid.conf" /etc/systemd/logind.conf.d/10-lid.conf
sudo install -Dm644 "$DOTFILES_DIR/systemd/etc/systemd/sleep.conf.d/10-hibernate-delay.conf" /etc/systemd/sleep.conf.d/10-hibernate-delay.conf

# Reload logind config; do not restart it (that kills the session). sleep.conf needs no reload.
sudo systemctl kill -s HUP systemd-logind

