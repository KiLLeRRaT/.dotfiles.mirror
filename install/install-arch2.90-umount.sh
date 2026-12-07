#!/bin/bash
set -e

# UMOUNT, EACH STEP IS SKIPPED IF ALREADY DONE SO THIS IS SAFE TO RE-RUN
if swapon --show=NAME --noheadings | grep -qx /mnt/swap/swapfile; then
	swapoff /mnt/swap/swapfile
fi
if mountpoint -q /mnt; then
	umount -R /mnt
fi
if [ -e /dev/mapper/root ]; then
	cryptsetup close root
fi

echo "Done"
