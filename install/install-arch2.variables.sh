#!/bin/bash
set -e

GREEN="\033[32m"
RESET="\033[0m"

# THE ARCH ISO'S COPY-ON-WRITE OVERLAY DEFAULTS TO 256M, WHICH FILLS UP WHEN CLONING AND INSTALLING TOOLS
COWSPACE_SIZE_MB=512
if mountpoint -q /run/archiso/cowspace; then
	cowspace_mb=$(df --output=size -BM /run/archiso/cowspace | tail -n1 | tr -dc '0-9')
	if [ "$cowspace_mb" -lt "$COWSPACE_SIZE_MB" ]; then
		echo -e "${GREEN}Increasing archiso cowspace from ${cowspace_mb}M to ${COWSPACE_SIZE_MB}M${RESET}"
		mount -o remount,size=${COWSPACE_SIZE_MB}M /run/archiso/cowspace
	fi
fi

# PREPARE THE LIVE ENVIRONMENT ONCE PER BOOT, NOT EVERY TIME A SCRIPT SOURCES THIS FILE
LIVE_ENV_PREPARED=/tmp/install-arch2.live-env-prepared
if [ ! -f "$LIVE_ENV_PREPARED" ]; then
	timedatectl set-ntp true
	sed -i 's/^#Color/Color/g' /etc/pacman.conf
	sed -i 's/^#ParallelDownloads = 5/ParallelDownloads = 10/g' /etc/pacman.conf
	pacman -Syy
	pacman -S archlinux-keyring --noconfirm --needed
	pacman -Sy --noconfirm --needed git fzf
	touch "$LIVE_ENV_PREPARED"
fi

# Function to get a variable value
GET_VAR() {
	local var_name="$1"
	local read_command="$2"
	local variables_file="variables"

	# Check if the variable is already set in the environment or the variables file
	if [[ -z "${!var_name}" ]]; then
		# Check if the variable exists in the variables file
		if grep -q "^${var_name}=" "$variables_file" 2>/dev/null; then
			# Source the variable from the file
			source "$variables_file"
		else
			# Ask the user for input if the variable is not set
			# read -p "Enter value for $var_name: " value
			if [ -z "$read_command" ]; then
				read -p "Enter value for $var_name: " value
			else
				value=$(eval echo $read_command)
			fi

			# Declare and set the variable in the current environment
			declare -g "$var_name"="$value"

			# Append the variable and its value to the variables file
			echo "$var_name=\"$value\"" >> "$variables_file"
		fi
	fi

	# Display the variable's value
	echo "${!var_name}"
}

# Ask a yes/no question with a default, e.g. "Install X? [Y/n]". Enter accepts the default.
# Stores "y" or "n" in the variables file like GET_VAR, so later scripts don't ask again.
# Usage: echo "VAR=$(GET_YN VAR <y|n> "Description of what answering yes does?")"
GET_YN() {
	local var_name="$1"
	local default="$2"
	local description="$3"
	local variables_file="variables"
	local hint answer

	if [[ -z "${!var_name}" ]] && grep -q "^${var_name}=" "$variables_file" 2>/dev/null; then
		source "$variables_file"
	fi

	if [[ -z "${!var_name}" ]]; then
		if [ "$default" == "y" ]; then hint="[Y/n]"; else hint="[y/N]"; fi
		while true; do
			# read -p writes the prompt to stderr, so it shows even inside $(...)
			read -r -p "$description $hint " answer
			answer="${answer:-$default}"
			case "${answer,,}" in
				y|yes) answer=y; break ;;
				n|no) answer=n; break ;;
				*) echo "Please answer y or n." >&2 ;;
			esac
		done
		declare -g "$var_name"="$answer"
		echo "$var_name=\"$answer\"" >> "$variables_file"
	fi

	echo "${!var_name}"
}
# EXAMPLES:
# echo "Age: $(GET_VAR AGE)"
# echo "DEV_BOOT="$(GET_VAR DEV_BOOT '/dev/$(lsblk --list | fzf --prompt="Please select DEV_BOOT: " | cut -d" " -f1)')

# echo "DEV_BOOT="$(GET_VAR DEV_BOOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_BOOT: " | cut -d" " -f1)')
# echo "DEV_ROOT="$(GET_VAR DEV_ROOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_ROOT: " | cut -d" " -f1)')
# echo "DEVICE_UUID="$(GET_VAR DEVICE_UUID '$(blkid | fzf --prompt="Please select the DEV_ROOT device for cryptsetup: " | sed -E "s/^.*UUID=\"(.{36})\" .*$/\1/")')
# echo "LUKS_PASSWORD=$(GET_VAR LUKS_PASSWORD)"
# echo "NEW_HOSTNAME=$(GET_VAR NEW_HOSTNAME)"
# echo "ROOT_PASSWORD=$(GET_VAR ROOT_PASSWORD)"
# echo "USERNAME=$(GET_VAR USERNAME)"
# echo "USER_PASSWORD=$(GET_VAR USER_PASSWORD)"
# echo "CONFIGURE_PACMAN_HOOKS=$(GET_VAR CONFIGURE_PACMAN_HOOKS)"
# echo "CONFIGURE_QEMU=$(GET_VAR CONFIGURE_QEMU)"
# echo "CONFIGURE_XORG_TAPTOCLICK=$(GET_VAR CONFIGURE_XORG_TAPTOCLICK)"

echo -e "${GREEN}Done setting variables${RESET}"
