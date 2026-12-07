#!/bin/bash
# Permanently roll root (@) back to a snapper snapshot, and put back the matching kernels/initramfs.
#
# Usage: sudo snapper-restore-root <snapshot-number> [--dry-run]
#        (list snapshots with: snapper -c root list)
#
# What it does:
#   1. Renames the current root subvolume @ to @.broken-<date> (kept, delete it once happy)
#   2. Creates a writable copy of @snapshots/<N>/snapshot as the new @
#   3. When /boot is a separate partition (unencrypted /boot), restores kernels, initramfs and microcode
#      from the newest /.bootbackup entry inside snapshot <N> (made by the bootbackup pacman hooks), after
#      saving the current /boot into @.broken-<date>/.bootbackup/<date>_before-restore
#   4. Reboot to finish
#
# Works from the normal system or from a snapshot booted via the GRUB "snapshots" menu.
# Expects the flat layout made by install-arch2: @ mounted at /, @snapshots mounted at /.snapshots.

set -euo pipefail

RED="\033[31m"
GREEN="\033[32m"
RESET="\033[0m"

usage() {
	sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'
	exit 1
}

SNAP=""
DRY_RUN=n
for arg in "$@"; do
	case "$arg" in
		--dry-run) DRY_RUN=y ;;
		-h|--help) usage ;;
		*) SNAP="$arg" ;;
	esac
done
[[ "$SNAP" =~ ^[0-9]+$ ]] || usage
[ "$(id -u)" -eq 0 ] || { echo "Run as root (sudo)"; exit 1; }

run() {
	echo "+ $*"
	[ "$DRY_RUN" == "y" ] || "$@"
}

SNAP_DIR=/.snapshots/$SNAP/snapshot
[ -d "$SNAP_DIR" ] || { echo -e "${RED}Snapshot $SNAP not found at $SNAP_DIR${RESET}"; exit 1; }

# THE BTRFS DEVICE BEHIND /.snapshots, E.G. /dev/mapper/root (findmnt SHOWS /dev/mapper/root[/@snapshots])
DEV=$(findmnt -no SOURCE /.snapshots | sed 's/\[.*//')
[ -b "$DEV" ] || { echo -e "${RED}Can't work out the btrfs device behind /.snapshots${RESET}"; exit 1; }

SEPARATE_BOOT=n
mountpoint -q /boot && [ "$(findmnt -no FSTYPE /boot)" != "btrfs" ] && SEPARATE_BOOT=y
BOOT_BACKUP=""
if [ "$SEPARATE_BOOT" == "y" ]; then
	# NAMES ARE YYYY_MM_DD_HH.MM.SS_{pre,post}, SO A NAME SORT IS CHRONOLOGICAL
	BOOT_BACKUP=$(ls -1d "$SNAP_DIR"/.bootbackup/2*_pre "$SNAP_DIR"/.bootbackup/2*_post 2> /dev/null | sort | tail -n1 || true)
fi

NOW=$(date +%Y-%m-%dT%H.%M.%S)
DESCRIPTION=$(sed -n 's:.*<description>\(.*\)</description>.*:\1:p' "/.snapshots/$SNAP/info.xml" 2> /dev/null || true)
DATE=$(sed -n 's:.*<date>\(.*\)</date>.*:\1:p' "/.snapshots/$SNAP/info.xml" 2> /dev/null || true)

echo "Snapshot:      $SNAP ($DATE UTC) ${DESCRIPTION:+- $DESCRIPTION}"
echo "Device:        $DEV"
echo "Current root:  @ -> @.broken-$NOW"
echo "New root:      @snapshots/$SNAP/snapshot -> @ (writable copy)"
if [ "$SEPARATE_BOOT" == "y" ]; then
	if [ -n "$BOOT_BACKUP" ]; then
		echo "/boot:         kernels/initramfs from ${BOOT_BACKUP#$SNAP_DIR}"
	else
		echo -e "/boot:         ${RED}no /.bootbackup in this snapshot, /boot will NOT be changed${RESET}"
		echo "               If its kernel differs from /boot, reinstall the kernel after rebooting into it"
		echo "               (pacman -U /var/cache/pacman/pkg/linux-<version>...), or boot linux-lts."
	fi
else
	echo "/boot:         part of the root subvolume, restored along with it"
fi
[ "$DRY_RUN" == "y" ] && echo -e "${GREEN}DRY RUN, nothing will be changed${RESET}"
echo
read -r -p "Roll root back to snapshot $SNAP? [y/N] " answer
[[ "${answer,,}" == y || "${answer,,}" == yes ]] || { echo "Aborted"; exit 0; }

TOP=$(mktemp -d /tmp/snapper-restore-root.XXXXXX)
cleanup() { mountpoint -q "$TOP" && umount "$TOP"; rmdir "$TOP"; }
trap cleanup EXIT

mount -o subvolid=5 "$DEV" "$TOP"
[ -d "$TOP/@" ] && [ -d "$TOP/@snapshots/$SNAP/snapshot" ] || {
	echo -e "${RED}Expected $TOP/@ and $TOP/@snapshots/$SNAP/snapshot in the btrfs top level${RESET}"
	exit 1
}

run mv "$TOP/@" "$TOP/@.broken-$NOW"
if ! run btrfs subvolume snapshot "$TOP/@snapshots/$SNAP/snapshot" "$TOP/@"; then
	echo -e "${RED}Snapshot failed, putting the original @ back${RESET}"
	run mv "$TOP/@.broken-$NOW" "$TOP/@"
	exit 1
fi

if [ "$SEPARATE_BOOT" == "y" ] && [ -n "$BOOT_BACKUP" ]; then
	run rsync -a --mkpath --delete --exclude=/archiso/ /boot/ "$TOP/@.broken-$NOW/.bootbackup/${NOW}_before-restore/"
	# ONLY KERNELS, INITRAMFS AND MICROCODE. GRUB, ITS CONFIG AND THE ARCH ISO ARE LEFT ALONE.
	run rsync -a --delete \
		--include='vmlinuz-*' --include='initramfs-*' --include='*-ucode.img' --exclude='*' \
		"$BOOT_BACKUP/" /boot/
fi

echo
echo -e "${GREEN}Rolled back to snapshot $SNAP. Reboot to start using it.${RESET}"
echo "Once you're happy, delete the old root:"
echo "  sudo mount -o subvolid=5 $DEV /mnt && sudo btrfs subvolume delete /mnt/@.broken-$NOW && sudo umount /mnt"
