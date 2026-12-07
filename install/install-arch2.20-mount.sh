#!/bin/bash
set -e

source install-arch2.variables.sh

echo "DEV_BOOT="$(GET_VAR DEV_BOOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_BOOT: " | cut -d" " -f1)')
echo ""
echo "DEV_ROOT="$(GET_VAR DEV_ROOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_ROOT: " | cut -d" " -f1)')
echo ""
echo "LUKS_PASSWORD=$(GET_VAR LUKS_PASSWORD)"
echo "ENCRYPTED_BOOT=$(GET_YN ENCRYPTED_BOOT n "Encrypt /boot? GRUB will ask for the LUKS password. Choose N for clevis/Tang network unlock.")"
source ./variables

# THE RUNNER (install-arch2.run.sh) HAS ALREADY ASKED, SO DON'T PROMPT TWICE
if [ -z "$INSTALL_ARCH2_RUNNER" ]; then
	echo -e "${GREEN}Press any key to mount volumes...${RESET}"
	read -n 1
fi


# PARTITION SETUP, EACH STEP IS SKIPPED IF ALREADY DONE SO THIS IS SAFE TO RE-RUN
if [ ! -e /dev/mapper/root ]; then
	echo -n "$LUKS_PASSWORD" | cryptsetup --allow-discards --persistent open $DEV_ROOT root -
fi

mountIfNeeded() {
	local target="$1"; shift
	if ! mountpoint -q "$target"; then
		mount "$@" "$target"
	fi
}

echo -e "${GREEN}Mounting volumes${RESET}"
BTRFS_OPTS="defaults,noatime,ssd,compress=zstd"
mountIfNeeded /mnt -o $BTRFS_OPTS,subvol=@ /dev/mapper/root
mountIfNeeded /mnt/home -o $BTRFS_OPTS,subvol=@home /dev/mapper/root
mountIfNeeded /mnt/.snapshots -o $BTRFS_OPTS,subvol=@snapshots /dev/mapper/root
mountIfNeeded /mnt/swap -o $BTRFS_OPTS,subvol=@swap /dev/mapper/root
mountIfNeeded /mnt/var/cache/pacman/pkg -o $BTRFS_OPTS,subvol=@pkg /dev/mapper/root
mountIfNeeded /mnt/var/log -o $BTRFS_OPTS,subvol=@log /dev/mapper/root
mountIfNeeded /mnt/var/lib/docker -o $BTRFS_OPTS,subvol=@docker /dev/mapper/root
mountIfNeeded /mnt/var/lib/libvirt -o $BTRFS_OPTS,subvol=@libvirt /dev/mapper/root

if [ "$ENCRYPTED_BOOT" == "y" ]; then
	mountIfNeeded /mnt/efi $DEV_BOOT
else
	mountIfNeeded /mnt/boot $DEV_BOOT
fi

# SIZE THE SWAPFILE TO RAM (ROUNDED UP TO THE NEXT GiB) SO THERE'S ALWAYS ROOM FOR A HIBERNATION IMAGE.
# mkswapfile MARKS IT NOCOW, SO compress=zstd DOESN'T APPLY TO IT.
if [ ! -f /mnt/swap/swapfile ]; then
	SWAP_SIZE_GB=$(awk '/^MemTotal:/ {printf "%d", ($2 / 1048576) + 1}' /proc/meminfo)
	echo -e "${GREEN}Creating ${SWAP_SIZE_GB}G swapfile (RAM size, for hibernation)${RESET}"
	btrfs filesystem mkswapfile --size ${SWAP_SIZE_GB}g --uuid clear /mnt/swap/swapfile
fi

if ! swapon --show=NAME --noheadings | grep -qx /mnt/swap/swapfile; then
	echo -e "${GREEN}Activating swapfile${RESET}"
	swapon /mnt/swap/swapfile
fi

echo -e "${GREEN}Done${RESET}"
