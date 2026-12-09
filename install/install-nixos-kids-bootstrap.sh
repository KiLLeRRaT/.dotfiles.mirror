#!/usr/bin/env bash
# BOOTSTRAPS AN INSTALL OF ONE OF THE KIDS' SCHOOL LAPTOPS FROM THE NIXOS MINIMAL ISO.
# CLONES THE PRIVATE FLEET REPO USING THE YUBIKEY'S RESIDENT SSH KEY, THEN STARTS ITS INSTALLER.
# NOTHING ABOUT THE MACHINES OR CHILDREN LIVES HERE: EVERYTHING ELSE IS IN THE PRIVATE REPO.
# USAGE (AS THE "nixos" USER ON THE LIVE ISO):
#   curl -fsSLO https://raw.githubusercontent.com/KiLLeRRaT/.dotfiles.mirror/refs/heads/master/install/install-nixos-kids-bootstrap.sh
#   bash install-nixos-kids-bootstrap.sh [REPO_URL]
set -euo pipefail

# TODO: SET TO THE PRIVATE GITHUB MIRROR OF THE FLEET REPO
REPO_URL="${1:-git@github.com:CHANGEME/CHANGEME.git}"
CLONE_DIR="$HOME/kids"
KEY_DIR="$HOME/.ssh/yubikey"

GREEN="\033[32m"
RED="\033[31m"
RESET="\033[0m"

online() { curl -fsS --max-time 5 -o /dev/null https://github.com; }

if ! online; then
	echo "No internet. Plug in ethernet, or connect to Wi-Fi in the next screen."
	read -r -p "Press Enter to open nmtui..."
	nmtui || true
	online || {
		echo -e "${RED}Still no internet, stopping.${RESET}"
		exit 1
	}
fi

if [ -d "$CLONE_DIR/.git" ]; then
	echo -e "${GREEN}Using the existing clone in $CLONE_DIR${RESET}"
else
	echo -e "${GREEN}Loading the resident SSH key from the YubiKey (PIN, then touch)${RESET}"
	mkdir -p "$KEY_DIR"
	chmod 700 "$HOME/.ssh" "$KEY_DIR"
	(cd "$KEY_DIR" && ssh-keygen -K)
	KEY=$(find "$KEY_DIR" -name 'id_*_sk_rk*' ! -name '*.pub' | head -n1)
	[ -n "$KEY" ] || {
		echo -e "${RED}No resident key came off the YubiKey.${RESET}"
		exit 1
	}

	echo -e "${GREEN}Cloning $REPO_URL (touch the YubiKey when it blinks)${RESET}"
	GIT_SSH_COMMAND="ssh -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new" \
		git clone "$REPO_URL" "$CLONE_DIR"
fi

echo -e "${GREEN}Starting the installer${RESET}"
exec sudo "$CLONE_DIR/install/run.sh"
