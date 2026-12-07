#!/bin/bash
set -e

source install-arch2.variables.sh

# ESP SIZE: ROOM FOR KERNELS/INITRAMFS PLUS A COPY OF THE ARCH ISO (~1.5G) FOR THE GRUB "Arch Linux ISO" ENTRY
ESP_SIZE=4G

# DISK SETUP: PICK A DISK, OPTIONALLY WIPE IT AND CREATE GPT WITH AN ESP + THE REST FOR LUKS/BTRFS.
# SKIPPED WHEN DEV_ROOT IS ALREADY IN ./variables (E.G. RE-RUNNING THIS SCRIPT).
if ! grep -q '^DEV_ROOT=' variables 2> /dev/null; then
	DISK=$(lsblk -dpno NAME,SIZE,MODEL -e 7,11 | fzf --prompt="Disk to install to: " | cut -d" " -f1)
	[ -n "$DISK" ] || { echo "No disk selected"; exit 1; }
	echo
	lsblk -o NAME,SIZE,FSTYPE,PARTTYPENAME,LABEL,MOUNTPOINTS "$DISK"
	echo
	read -r -p "Wipe $DISK and create a $ESP_SIZE EFI (FAT32) partition + the rest for LUKS/btrfs? [y/N] " wipe
	if [[ "${wipe,,}" == y || "${wipe,,}" == yes ]]; then
		read -r -p "This ERASES EVERYTHING on $DISK. Type the disk name ($DISK) to confirm: " confirm
		if [ "$confirm" != "$DISK" ]; then
			echo "Confirmation didn't match, nothing was changed."
			exit 1
		fi
		echo -e "${GREEN}Partitioning $DISK${RESET}"
		wipefs --all "$DISK"
		sgdisk --zap-all "$DISK"
		sgdisk -n 1:0:+$ESP_SIZE -t 1:ef00 -c 1:EFI \
			-n 2:0:0 -t 2:8309 -c 2:cryptroot "$DISK"
		partprobe "$DISK"
		udevadm settle
		mapfile -t PARTS < <(lsblk -lnpo NAME,TYPE "$DISK" | awk '$2 == "part" {print $1}')
		DEV_BOOT=${PARTS[0]}
		DEV_ROOT=${PARTS[1]}
		echo -e "${GREEN}Formatting $DEV_BOOT as FAT32${RESET}"
		mkfs.fat -F 32 -n EFI "$DEV_BOOT"
		echo "DEV_BOOT=\"$DEV_BOOT\"" >> variables
		echo "DEV_ROOT=\"$DEV_ROOT\"" >> variables
		echo "ESP_CREATED=\"y\"" >> variables
		lsblk -o NAME,SIZE,FSTYPE,PARTTYPENAME,PARTLABEL "$DISK"
	else
		echo "Keeping the existing partitions on $DISK, pick the EFI and root partitions next."
	fi
fi

echo "DEV_BOOT="$(GET_VAR DEV_BOOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_BOOT (EFI partition): " | cut -d" " -f1)')
echo ""
echo "DEV_ROOT="$(GET_VAR DEV_ROOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_ROOT (will be LUKS formatted): " | cut -d" " -f1)')
echo ""
echo "LUKS_PASSWORD=$(GET_VAR LUKS_PASSWORD)"
echo "ENCRYPTED_BOOT=$(GET_YN ENCRYPTED_BOOT n "Encrypt /boot? GRUB will ask for the LUKS password. Choose N for clevis/Tang network unlock.")"
source ./variables

if [ "$(blkid -s TYPE -o value "$DEV_BOOT")" != "vfat" ]; then
	read -r -p "$DEV_BOOT isn't FAT formatted. Format it as FAT32 for the EFI partition? [y/N] " fmt
	if [[ "${fmt,,}" == y || "${fmt,,}" == yes ]]; then
		mkfs.fat -F 32 -n EFI "$DEV_BOOT"
	else
		echo "An EFI partition needs to be FAT32, stopping."
		exit 1
	fi
fi

# THE RUNNER (install-arch2.run.sh) HAS ALREADY ASKED, SO DON'T PROMPT TWICE
if [ -z "$INSTALL_ARCH2_RUNNER" ]; then
	echo -e "${GREEN}Press any key to start partitioning...${RESET}"
	read -n 1
fi

echo -e "${GREEN}Creating LUKS and BTRFS filesystems on $DEV_ROOT${RESET}"
echo -n "$LUKS_PASSWORD" | cryptsetup luksFormat --pbkdf pbkdf2 $DEV_ROOT -
echo -n "$LUKS_PASSWORD" | cryptsetup luksOpen $DEV_ROOT root -
mkfs.btrfs --label system /dev/mapper/root
mount /dev/mapper/root /mnt

echo -e "${GREEN}Creating subvolumes${RESET}"
btrfs subvol create /mnt/@
btrfs subvol create /mnt/@home
btrfs subvol create /mnt/@snapshots
btrfs subvol create /mnt/@swap
btrfs subvol create /mnt/@pkg
btrfs subvol create /mnt/@log
btrfs subvol create /mnt/@docker
btrfs subvol create /mnt/@libvirt

umount -R /mnt
mount -o defaults,noatime,ssd,compress=zstd,subvol=@ /dev/mapper/root /mnt

echo -e "${GREEN}Creating directories in ${DEV_ROOT}${RESET}"

if [ "$ENCRYPTED_BOOT" == "y" ]; then
	mkdir -p /mnt/efi
else
	mkdir -p /mnt/boot
fi

mkdir -p /mnt/home
mkdir -p /mnt/.snapshots
mkdir -p /mnt/swap
mkdir -p /mnt/var/cache/pacman/pkg
mkdir -p /mnt/var/log
mkdir -p /mnt/var/lib/docker
mkdir -p /mnt/var/lib/libvirt

umount -R /mnt

cryptsetup close root

echo -e "${GREEN}Done${RESET}"
