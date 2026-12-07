#!/bin/bash
# Runs the install-arch2.* steps in order, asking before each one.
# Usage: ./install-arch2.run.sh [STEP]   e.g. ./install-arch2.run.sh 50 to resume from step 50

cd "$(dirname "$0")"

GREEN="\033[32m"
RED="\033[31m"
RESET="\033[0m"

# STEP|SCRIPT|DEFAULT|DESCRIPTION
STEPS=(
	"10|install-arch2.10-partition.sh|n|Partition: LUKS format and create btrfs subvolumes (ERASES the root device)"
	"20|install-arch2.20-mount.sh|y|Mount: open LUKS, mount subvolumes and boot partition, create swapfile"
	"30|install-arch2.30-install.sh|y|Install: pacstrap base system, users, mkinitcpio, GRUB, services"
	"50|install-arch2.50-arch-chroot.sh|y|Configure: dotfiles, stow, AUR packages, clevis"
	"90|install-arch2.90-umount.sh|y|Unmount: swapoff, unmount everything and close LUKS"
)

START_STEP="${1:-0}"
if ! [[ "$START_STEP" =~ ^[0-9]+$ ]]; then
	echo "Usage: $0 [STEP]   (steps: 10 20 30 50 90)"
	exit 1
fi

export INSTALL_ARCH2_RUNNER=1

for entry in "${STEPS[@]}"; do
	IFS='|' read -r step script default description <<< "$entry"
	[ "$step" -lt "$START_STEP" ] && continue

	if [ "$default" == "y" ]; then hint="[Y/n/q]"; else hint="[y/N/q]"; fi
	while true; do
		echo
		read -r -p "$(echo -e "${GREEN}Step $step${RESET}: $description. Run $script? $hint ")" answer
		answer="${answer:-$default}"
		case "${answer,,}" in
			y|yes) run=y; break ;;
			n|no) run=n; break ;;
			q|quit) echo "Stopping. Resume with: $0 $step"; exit 0 ;;
			*) echo "Please answer y, n or q." ;;
		esac
	done

	if [ "$run" == "n" ]; then
		echo "Skipping step $step"
		continue
	fi

	if ! ./"$script"; then
		echo -e "${RED}Step $step ($script) failed.${RESET} Fix the problem, then resume with: $0 $step"
		exit 1
	fi
done

echo -e "${GREEN}All steps done${RESET}"
