#!/bin/bash
# Review and fix the firmware (UEFI NVRAM) boot entries for this install's GRUB, interactively.
#
# Usage: sudo efi-boot-entries [--esp-dev /dev/XXX]
#   --esp-dev DEV   the EFI partition GRUB is installed on. Defaults to whatever is mounted at /efi or /boot.
#
# Lists the boot entries, flags ones pointing at partitions that no longer exist on any disk (e.g. left over
# from a previous install on a wiped disk) and whether this install has an entry. Nothing is changed without
# asking: you can create the GRUB entry, remove entries, or move the GRUB entry to the front of the boot order.

set -euo pipefail

LOADER='\EFI\GRUB\grubx64.efi'
LABEL=GRUB
GREEN="\033[32m"
RED="\033[31m"
YELLOW="\033[33m"
RESET="\033[0m"

ESP_DEV=""
while [ $# -gt 0 ]; do
	case "$1" in
		--esp-dev) ESP_DEV="$2"; shift ;;
		-h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown option: $1"; exit 1 ;;
	esac
	shift
done
[ "$(id -u)" -eq 0 ] || { echo "Run as root (sudo)"; exit 1; }
[ -d /sys/firmware/efi/efivars ] || { echo "Not booted in UEFI mode, nothing to do"; exit 0; }

if [ -z "$ESP_DEV" ]; then
	for dir in /efi /boot; do
		if mountpoint -q "$dir" && [ "$(findmnt -no FSTYPE "$dir")" == "vfat" ]; then
			ESP_DEV=$(findmnt -no SOURCE "$dir")
			break
		fi
	done
fi
[ -b "$ESP_DEV" ] || { echo "Can't find the EFI partition, pass --esp-dev /dev/XXX"; exit 1; }

ESP_PARTUUID=$(blkid -s PARTUUID -o value "$ESP_DEV" | tr '[:upper:]' '[:lower:]')
ESP_DISK=/dev/$(lsblk -no PKNAME "$ESP_DEV")
ESP_PARTNUM=$(cat "/sys/class/block/$(basename "$(readlink -f "$ESP_DEV")")/partition")
# EVERY PARTITION ID ON EVERY ATTACHED DISK, TO SPOT ENTRIES POINTING AT PARTITIONS THAT ARE GONE
KNOWN_PARTUUIDS=" $(lsblk -rno PARTUUID | tr '[:upper:]' '[:lower:]' | tr '\n' ' ') "

# FILLS: ENTRY_NUMS, ENTRY_DESC, OUR_ENTRY (BOOTNUM OF THE GRUB ENTRY FOR THIS ESP, IF ANY), DEAD_ENTRIES
scan() {
	ENTRY_NUMS=()
	ENTRY_DESC=()
	OUR_ENTRY=""
	DEAD_ENTRIES=()
	local line num label rest partuuid status
	while IFS= read -r line; do
		[[ "$line" =~ ^Boot([0-9A-Fa-f]{4})(\*?)\ (.*)$ ]] || continue
		num=${BASH_REMATCH[1]}
		rest=${BASH_REMATCH[3]}
		label=${rest%%$'\t'*}
		status=""
		partuuid=""
		if [[ "$rest" =~ HD\([0-9]+,GPT,([0-9A-Fa-f-]+), ]]; then
			partuuid=$(echo "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')
			if [[ "$KNOWN_PARTUUIDS" != *" $partuuid "* ]]; then
				status="${RED}[partition no longer exists]${RESET}"
				DEAD_ENTRIES+=("$num")
			elif [ "$partuuid" == "$ESP_PARTUUID" ] && [[ "${rest,,}" == *'\efi\grub\grubx64.efi'* ]]; then
				status="${GREEN}[this install]${RESET}"
				OUR_ENTRY=$num
			fi
		fi
		ENTRY_NUMS+=("$num")
		ENTRY_DESC+=("Boot$num  $label  $status")
	done < <(efibootmgr)
}

show() {
	echo
	echo "EFI boot order: $(efibootmgr | sed -n 's/^BootOrder: //p')"
	local i
	for i in "${!ENTRY_DESC[@]}"; do
		echo -e "  ${ENTRY_DESC[$i]}"
	done
	echo
	if [ -z "$OUR_ENTRY" ]; then
		# printf %s, NOT echo -e: echo -e WOULD TURN THE \E IN \EFI INTO AN ESCAPE CHARACTER
		printf "${YELLOW}No boot entry for this install's GRUB (%s on %s). Recommended: [c]reate.${RESET}\n" "$LOADER" "$ESP_DEV"
	fi
	if [ ${#DEAD_ENTRIES[@]} -gt 0 ]; then
		echo -e "${YELLOW}Entries pointing at partitions that no longer exist: ${DEAD_ENTRIES[*]}. Recommended: [r]emove.${RESET}"
	fi
}

while true; do
	scan
	show
	read -r -p "[c]reate GRUB entry, [r]emove an entry, move GRUB [f]irst in boot order, [d]one (default) " choice
	case "${choice,,}" in
		c)
			if [ -n "$OUR_ENTRY" ]; then
				echo "Boot$OUR_ENTRY already boots this install"
			else
				# efibootmgr PUTS THE NEW ENTRY AT THE FRONT OF THE BOOT ORDER
				efibootmgr -q --create --disk "$ESP_DISK" --part "$ESP_PARTNUM" --loader "$LOADER" --label "$LABEL"
				echo -e "${GREEN}Created a $LABEL entry for $ESP_DEV${RESET}"
			fi
			;;
		r)
			default=""
			[ ${#DEAD_ENTRIES[@]} -gt 0 ] && default=${DEAD_ENTRIES[0]}
			read -r -p "Boot number to remove (e.g. 0002)${default:+ [$default]}: " num
			num=${num:-$default}
			num=${num#Boot}
			if [[ " ${ENTRY_NUMS[*]} " == *" ${num^^} "* ]]; then
				read -r -p "Remove Boot${num^^}? [y/N] " confirm
				if [[ "${confirm,,}" == y ]]; then
					efibootmgr -q -b "$num" -B
					echo "Removed Boot${num^^}"
				fi
			else
				echo "No entry Boot$num"
			fi
			;;
		f)
			if [ -z "$OUR_ENTRY" ]; then
				echo "No entry for this install yet, [c]reate one first"
			else
				order=$(efibootmgr | sed -n 's/^BootOrder: //p' | tr ',' '\n' | grep -vix "$OUR_ENTRY" | paste -sd,)
				efibootmgr -q -o "$OUR_ENTRY${order:+,$order}"
				echo -e "${GREEN}Boot$OUR_ENTRY is now first${RESET}"
			fi
			;;
		""|d) break ;;
		*) echo "Please choose c, r, f or d" ;;
	esac
done
