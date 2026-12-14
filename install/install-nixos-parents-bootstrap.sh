#!/usr/bin/env bash
# BOOTSTRAP FOR A NIXOS LIVE ISO (MINIMAL), RUN AS THE DEFAULT `nixos` USER. MAKES THIS MACHINE'S
# DEPLOY KEY IN RAM, WAITS FOR IT TO BE ADDED ON GITHUB (READ-ONLY), CLONES WITH IT, THEN STARTS THE
# INSTALLER FROM THE CLONE (KIDS ADR-0020).
# USAGE: curl -fsSLO <url of this file> && bash install-nixos-parents-bootstrap.sh
set -euo pipefail

REPO="git@github.com:KiLLeRRaT/.dotfiles.nixos-parents.mirror.git"
REPO_WEB="https://github.com/KiLLeRRaT/.dotfiles.nixos-parents.mirror/settings/keys"
CLONE_DIR="$HOME/parents"
# MUST MATCH WORK_DIR IN install/lib.sh OF THE CLONED REPO (THE KEY PATH IS A CONTRACT, KIDS ADR-0020)
WORK_DIR=/tmp/parents-install
KEY="$WORK_DIR/deploy_ed25519"
# GITHUB'S ED25519 HOST KEY, PINNED. SAME KEY AS modules/updates.nix IN THE CLONED REPO
GITHUB_HOST_KEY="github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"

GREEN="\033[32m"
RED="\033[31m"
YELLOW="\033[33m"
RESET="\033[0m"

info() { echo -e "${GREEN}$*${RESET}"; }
warn() { echo -e "${YELLOW}$*${RESET}"; }
die() {
	echo -e "${RED}$*${RESET}" >&2
	exit 1
}

online() { curl -fsS --max-time 5 https://github.com >/dev/null 2>&1; }

# 1. NETWORK
if ! online; then
	warn "No network. Connect with ethernet, or Wi-Fi via: sudo nmtui"
	read -r -p "Launch nmtui now? [Y/n] " answer
	case "${answer:-y}" in
	[Yy]*) sudo nmtui ;;
	esac
	online || die "Still offline. Connect, then run this script again."
fi

# 2. THE DEPLOY KEY LIVES IN RAM ONLY. A RE-RUN KEEPS THE KEY ALREADY REGISTERED ON GITHUB
mkdir -p "$WORK_DIR"
chmod 700 "$WORK_DIR"
read -r -p "Hostname of this machine (for the key comment and title): " NAME
[ -n "$NAME" ] || die "A name is needed."
if [ -f "$KEY" ]; then
	info "Keeping the deploy key from an earlier run"
else
	ssh-keygen -q -t ed25519 -N '' -C "deploy@$NAME" -f "$KEY"
	info "Generated $KEY"
fi
echo "$GITHUB_HOST_KEY" >"$WORK_DIR/known_hosts"

# 3. SHOW THE PUBLIC KEY: TEXT, THEN A QR CODE FOR A PHONE
echo
cat "$KEY.pub"
echo
nix --extra-experimental-features 'nix-command flakes' shell nixpkgs#qrencode \
	-c qrencode -t ansiutf8 <"$KEY.pub" || warn "No QR code (qrencode failed). Use the text above."
echo
info "On GitHub, open: $REPO_WEB"
echo "  Add deploy key > title '$NAME' > paste the key above."
echo "  Leave 'Allow write access' UNTICKED."

# 4. WAIT UNTIL GITHUB ACCEPTS THE KEY (KIDS ADR-0020)
GIT_SSH_COMMAND="ssh -i $KEY -o IdentitiesOnly=yes -o UserKnownHostsFile=$WORK_DIR/known_hosts"
GIT_SSH_COMMAND="$GIT_SSH_COMMAND -o StrictHostKeyChecking=yes"
export GIT_SSH_COMMAND
while true; do
	echo
	read -r -p "Press Enter once the key is added on GitHub... "
	if git ls-remote "$REPO" HEAD >/dev/null; then
		info "GitHub accepts the key"
		break
	fi
	warn "GitHub refused the key. It is probably not added yet, or was pasted wrongly."
	read -r -p "Retry [R] or quit [q]? " answer
	case "${answer:-r}" in
	[Qq]*) die "Stopped. Re-run this script to continue with the same key." ;;
	esac
done

# 5. CLONE WITH THE SAME KEY, OR UPDATE AN EARLIER CLONE
if [ -d "$CLONE_DIR" ]; then
	info "Updating $CLONE_DIR"
	git -C "$CLONE_DIR" pull --ff-only
else
	info "Cloning into $CLONE_DIR"
	git clone "$REPO" "$CLONE_DIR"
fi

# 6. HAND OVER TO THE INSTALLER IN THE CLONE (STEP 20 PICKS UP THE KEY FROM $KEY)
exec sudo "$CLONE_DIR/install/run.sh"
