#!/bin/bash
set -e

# TODO:
# - [ ] GREETER CUSTOMISATION
# - [ ] YubiKey
# - [ ] Oneshot service to run:
#         betterlockscreen -u ~/.dotfiles/images/
#         ufw rules and enable

source install-arch2.variables.sh

echo "NEW_HOSTNAME=$(GET_VAR NEW_HOSTNAME)"
echo "USERNAME=$(GET_VAR USERNAME)"
echo "CONFIGURE_PACMAN_HOOKS=$(GET_YN CONFIGURE_PACMAN_HOOKS y "Install the pacman hooks from ~/.dotfiles/pacman/hooks into /etc/pacman.d/hooks?")"
echo "ENCRYPTED_BOOT=$(GET_YN ENCRYPTED_BOOT n "Encrypt /boot? GRUB will ask for the LUKS password. Choose N for clevis/Tang network unlock.")"
echo "SSH_AUTHORIZED_KEY=$(GET_YN SSH_AUTHORIZED_KEY y "Authorize ~/.dotfiles/ssh/.ssh/id_ed25519.pub for SSH logins as your user, and disable SSH password logins?")"
# GET_VAR/GET_YN RUN INSIDE $(...), A SUBSHELL, SO RELOAD ./variables BEFORE TESTING AN ANSWER
source ./variables

# CLEVIS/TANG NETWORK UNLOCK, ONLY MAKES SENSE WITH AN UNENCRYPTED /boot (GRUB WOULD PROMPT ANYWAY)
if [ "$ENCRYPTED_BOOT" != "y" ]; then
	echo "CONFIGURE_CLEVIS=$(GET_YN CONFIGURE_CLEVIS y "Unlock root automatically at boot using clevis/Tang network servers? The LUKS password still works as a fallback.")"
	source ./variables
	if [ "$CONFIGURE_CLEVIS" == "y" ]; then
		echo "DEV_ROOT=$(GET_VAR DEV_ROOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_ROOT: " | cut -d" " -f1)')"
		echo "LUKS_PASSWORD=$(GET_VAR LUKS_PASSWORD)"
		# COMMA SEPARATED, NO SPACES, SO IT SURVIVES GET_VAR'S eval
		echo "TANG_URLS=$(GET_VAR TANG_URLS '$(printf "%s\n" http://tang-1.maclaurin.gouws.org:1234 http://tang-1.rudie.gouws.org:1234 http://tang-1.gouws.org:1234 http://sierrafoxtrot.gouws.org:1234 | fzf --multi --prompt="Tang servers, TAB to select multiple: " | paste -sd,)')"
		source ./variables
		TANG_COUNT=$(echo "$TANG_URLS" | tr ',' '\n' | grep -c .)
		echo "How many of the $TANG_COUNT Tang servers must respond to unlock at boot? (1-$TANG_COUNT)"
		echo "TANG_THRESHOLD=$(GET_VAR TANG_THRESHOLD)"
		echo "CLEVIS_IFACE=$(GET_VAR CLEVIS_IFACE '$(printf "%s\n" eth0 wlan0 | fzf --prompt="Initramfs network interface for clevis: ")')"
		source ./variables
		if [ "$CLEVIS_IFACE" == "wlan0" ]; then
			echo "CLEVIS_WIFI_SSID=$(GET_VAR CLEVIS_WIFI_SSID)"
			echo "CLEVIS_WIFI_PASSWORD=$(GET_VAR CLEVIS_WIFI_PASSWORD)"
		fi
	fi
fi
source ./variables

if [ "$CONFIGURE_CLEVIS" == "y" ]; then
	TANG_COUNT=$(echo "$TANG_URLS" | tr ',' '\n' | grep -c . || true)
	if [ -z "$TANG_URLS" ] || ! [[ "$TANG_THRESHOLD" =~ ^[0-9]+$ ]] || [ "$TANG_THRESHOLD" -lt 1 ] || [ "$TANG_THRESHOLD" -gt "$TANG_COUNT" ]; then
		echo -e "\033[31mInvalid clevis config: TANG_URLS='$TANG_URLS' TANG_THRESHOLD='$TANG_THRESHOLD' (must be 1-$TANG_COUNT). Fix ./variables and re-run.${RESET}"
		exit 1
	fi
	# EVERY SELECTED SERVER HAS TO ANSWER WHEN BINDING: sss ENCRYPTS A SHARE TO EACH ONE. THE THRESHOLD ONLY
	# APPLIES WHEN UNLOCKING. CHECK NOW, BEFORE THE LONG AUR BUILDS, RATHER THAN FAILING AT THE BIND.
	TANG_UNREACHABLE=()
	for url in ${TANG_URLS//,/ }; do
		if curl -sf --max-time 5 "$url/adv" > /dev/null; then
			echo -e "${GREEN}Tang reachable: $url${RESET}"
		else
			echo -e "\033[31mTang NOT reachable: $url${RESET}"
			TANG_UNREACHABLE+=("$url")
		fi
	done
	if [ ${#TANG_UNREACHABLE[@]} -gt 0 ]; then
		echo -e "\033[31mclevis needs every selected Tang server to be reachable while binding (the threshold only"
		echo -e "applies when unlocking). Fix the network, or remove the unreachable servers from TANG_URLS (and lower"
		echo -e "TANG_THRESHOLD if needed) in ./variables, then re-run.${RESET}"
		exit 1
	fi
fi

# THE RUNNER (install-arch2.run.sh) HAS ALREADY ASKED, SO DON'T PROMPT TWICE
if [ -z "$INSTALL_ARCH2_RUNNER" ]; then
	echo -e "${GREEN}Press any key to start installation...${RESET}"
	read -n1
fi

# EXEC AS THE USER WITH OWN ENV VARS
arch-chroot2() {
	arch-chroot -u $USERNAME /mnt /usr/bin/env -i \
		HOME=/home/$USERNAME \
		USER=$USERNAME \
		HOST=$NEW_HOSTNAME \
		PATH=/usr/local/sbin:/usr/local/bin:/usr/bin \
		"$@"
}

# A BROKEN AUR PACKAGE (E.G. A STALE CHECKSUM UPSTREAM) SHOULDN'T STOP THE WHOLE INSTALL: FAILURES ARE
# COLLECTED AND LISTED AT THE END. ALREADY INSTALLED PACKAGES ARE SKIPPED SO RE-RUNS DON'T REBUILD EVERYTHING
# (yay -Syu HANDLES UPDATES LATER). yay RESOLVES AUR AND REPO DEPENDENCIES ITSELF, USING sudo, WHICH THE
# TEMPORARY NOPASSWD RULE BELOW ALLOWS WITHOUT PROMPTING.
FAILED_AUR=()
installAurPackage() {
	if arch-chroot /mnt pacman -Qq | grep -qx "$1"; then
		echo "$1 is already installed, skipping"
		return 0
	fi
	echo "Installing $1"
	# A FAILED BUILD MUSTN'T TRIP set -e, IT'S RECORDED IN FAILED_AUR INSTEAD
	if ! arch-chroot2 yay -S --noconfirm --needed --answerclean None --answerdiff None --answeredit None \
		--removemake --cleanafter "$1"; then
		echo -e "\033[31mAUR package $1 failed, continuing without it${RESET}"
		FAILED_AUR+=("$1")
	fi
}

echo -e "${GREEN}Creating xdg-user-dirs${RESET}" # FOR 1Password download dir and other apps that use XDG directories
arch-chroot2 xdg-user-dirs-update

echo -e "${GREEN}Cloning dotfiles${RESET}"
if [ ! -d /mnt/home/$USERNAME/.dotfiles ]; then
	arch-chroot -u $USERNAME /mnt git clone https://forgejo.gouws.org/albert/.dotfiles /home/$USERNAME/.dotfiles
fi

if [ "$SSH_AUTHORIZED_KEY" == "y" ]; then
	echo -e "${GREEN}Authorizing SSH key and disabling SSH password logins${RESET}"
	PUBKEY=$(cat /mnt/home/$USERNAME/.dotfiles/ssh/.ssh/id_ed25519.pub)
	arch-chroot -u $USERNAME /mnt /bin/bash -c "install -d -m 700 /home/$USERNAME/.ssh && touch /home/$USERNAME/.ssh/authorized_keys && chmod 600 /home/$USERNAME/.ssh/authorized_keys"
	if ! grep -qxF "$PUBKEY" /mnt/home/$USERNAME/.ssh/authorized_keys; then
		echo "$PUBKEY" >> /mnt/home/$USERNAME/.ssh/authorized_keys
	fi
	# DROP-INS ARE READ BEFORE THE REST OF sshd_config, AND sshd KEEPS THE FIRST VALUE IT SEES
	if ! grep -q '^Include /etc/ssh/sshd_config.d/\*.conf' /mnt/etc/ssh/sshd_config; then
		sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /mnt/etc/ssh/sshd_config
	fi
	mkdir -p /mnt/etc/ssh/sshd_config.d
	cat > /mnt/etc/ssh/sshd_config.d/10-key-only.conf <<- EOF
		# WRITTEN BY install-arch2.50-arch-chroot.sh: KEY LOGINS ONLY
		PasswordAuthentication no
		KbdInteractiveAuthentication no
	EOF
	# sshd -t NEEDS HOST KEYS, WHICH OTHERWISE ONLY GET CREATED ON FIRST BOOT
	arch-chroot /mnt ssh-keygen -A
	arch-chroot /mnt sshd -t
fi

echo -e "${GREEN}Generating host config${RESET}"
arch-chroot2 /home/$USERNAME/.dotfiles/nvim-lua/.config/nvim/generateHostConfig.sh

if [ "$CONFIGURE_PACMAN_HOOKS" == "y" ]; then
	echo -e "${GREEN}Configure Pacman Hooks${RESET}"
	mkdir -p /mnt/etc/pacman.d/hooks
	cp /mnt/home/$USERNAME/.dotfiles/pacman/hooks/* /mnt/etc/pacman.d/hooks/
fi

echo -e "${GREEN}Running stow${RESET}"
# USE THIS HOST'S xinitrc IF THERE IS ONE, OTHERWISE FALL BACK TO arch-agouws'S (GENERIC: xrdb, KEY REPEAT, i3)
XINITRC_HOST=$NEW_HOSTNAME
if [ ! -d /mnt/home/$USERNAME/.dotfiles/hosts/$XINITRC_HOST/xinitrc ]; then
	echo "No hosts/$XINITRC_HOST/xinitrc, using hosts/arch-agouws/xinitrc"
	XINITRC_HOST=arch-agouws
fi
arch-chroot -u $USERNAME /mnt /bin/bash -c "cd /home/$USERNAME/.dotfiles/hosts/$XINITRC_HOST && stow -t /home/$USERNAME xinitrc"
# arch-chroot /mnt mv /etc/lightdm/lightdm-gtk-greeter.conf{,.bak}
arch-chroot /mnt /bin/bash -c "cd /home/$USERNAME/.dotfiles && stow -t / lightdm"
# SYSTEM-WIDE DCONF DEFAULTS (DARK MODE FOR GTK/PORTAL APPS), COMPILED INTO /etc/dconf/db/local
arch-chroot /mnt /bin/bash -c "cd /home/$USERNAME/.dotfiles && stow -t / dconf"
arch-chroot /mnt dconf update
if [ "$CONFIGURE_VM_GUEST" == "y" ]; then
	# AUTO-RESIZE WITH THE virt-manager WINDOW, SEE qemu-guest/usr/local/bin/x-resize
	arch-chroot /mnt /bin/bash -c "cd /home/$USERNAME/.dotfiles && stow -t / qemu-guest"
fi


mkdir -p /mnt/usr/share/backgrounds/$USERNAME
arch-chroot /mnt /bin/bash -c "cd /home/$USERNAME/.dotfiles && stow -t /usr/share/backgrounds/$USERNAME images"
arch-chroot -u $USERNAME /mnt /bin/bash -c "cd /home/$USERNAME/.dotfiles && stow alacritty betterlockscreen dmenurc dosbox dunst flameshot fontconfig fonts gitconfig gtk-2.0 gtk-3.0 gtk-4.0 i3 nvim-lua oh-my-posh picom ranger tmux zshrc"
# --no-folding KEEPS ~/.ssh A REAL 700 DIR WITH PER-FILE SYMLINKS, SO known_hosts/authorized_keys/config.d STAY OUT OF THE REPO
# ssh REFUSES A GROUP/WORLD-WRITABLE CONFIG, SO 600 ON THE TARGET (PERMS FOLLOW THE SYMLINK)
arch-chroot -u $USERNAME /mnt /bin/bash -c "install -d -m 700 /home/$USERNAME/.ssh /home/$USERNAME/.ssh/config.d && cd /home/$USERNAME/.dotfiles && stow --no-folding ssh && chmod 600 /home/$USERNAME/.dotfiles/ssh/.ssh/config"


echo -e "${GREEN}Let's copy our gtk configs to /root, so that root has the same theme${RESET}"
cp /mnt/home/$USERNAME/.dotfiles/gtk-2.0/.gtkrc-2.0 /mnt/root
mkdir -p /mnt/root/.config
cp -r /mnt/home/$USERNAME/.dotfiles/gtk-3.0/.config/gtk-3.0 /mnt/root/.config
cp -r /mnt/home/$USERNAME/.dotfiles/gtk-4.0/.config/gtk-4.0 /mnt/root/.config




echo -e "${GREEN}----------------------------------------${RESET}"
echo -e "${GREEN}Installing AUR Packages${RESET}"
echo -e "${GREEN}----------------------------------------${RESET}"

# yay NEEDS sudo FOR pacman, SO LET THE USER USE IT WITHOUT A PASSWORD UNTIL THIS SCRIPT EXITS (EVEN ON FAILURE)
SUDOERS_TMP=/mnt/etc/sudoers.d/99-install-arch2-nopasswd
echo "$USERNAME ALL=(ALL:ALL) NOPASSWD: ALL" > $SUDOERS_TMP
chmod 440 $SUDOERS_TMP
trap 'rm -f $SUDOERS_TMP' EXIT

# BOOTSTRAP yay ITSELF WITH makepkg, EVERYTHING ELSE GOES THROUGH yay
if ! arch-chroot /mnt pacman -Qq | grep -qx yay-bin; then
	echo -e "${GREEN}Bootstrapping yay${RESET}"
	arch-chroot2 /bin/bash -l -- <<- EOF
		set -e
		rm -rf /tmp/yay-bin
		git clone https://aur.archlinux.org/yay-bin.git /tmp/yay-bin
		cd /tmp/yay-bin
		makepkg -si --noconfirm
		rm -rf /tmp/yay-bin
	EOF
fi
arch-chroot2 yay -Y --gendb
arch-chroot2 yay -Y --devel --save

installAurPackage zsh-vi-mode
installAurPackage xautolock
installAurPackage oh-my-posh-bin
installAurPackage brave-bin
# installAurPackage aspnet-runtime-bin
# installAurPackage dotnet-runtime-bin
# installAurPackage dotnet-sdk-bin



arch-chroot2 /bin/bash -l -- <<- EOF
	curl -sS https://downloads.1password.com/linux/keys/1password.asc | gpg --import
	echo Need to make sure gnome-keyring is correctly setup otherwise 2fa keys wont be remembered.
EOF

installAurPackage 1password


# No `auth ... pam_gnome_keyring.so` line: it hands the login password to gnome-keyring, which then
# re-keys the login keyring to it. That breaks hosts whose keyring is unlocked by the YubiKey
# (scripts/keyring-unlock.md). The session line only starts the daemon.
[ -f /mnt/etc/pam.d/login.bak ] || cp /mnt/etc/pam.d/login /mnt/etc/pam.d/login.bak
cat <<- EOF > /mnt/etc/pam.d/login
	#%PAM-1.0
	auth       required     pam_securetty.so
	auth       requisite    pam_nologin.so
	auth       include      system-local-login
	account    include      system-local-login
	session    include      system-local-login
	session    optional     pam_gnome_keyring.so auto_start
	password   include      system-local-login
EOF


cp /mnt/usr/lib/pam.d/polkit-1 /mnt/etc/pam.d/polkit-1

installAurPackage otf-san-francisco

arch-chroot /mnt pacman -Sy --noconfirm --needed p7zip
installAurPackage otf-san-francisco-mono

installAurPackage pa-applet-git
installAurPackage dracula-gtk-theme
installAurPackage dracula-icons-git
# installAurPackage as-tree

arch-chroot /mnt pacman -Sy --noconfirm --needed python-dbus python-setuptools gtksourceview3
installAurPackage snapper-gui-git

# PROBLEMS WITH DOTNET OR SOMETHING, MAYBE JUST CHROOT RELATED??? LEAVE FOR NOW
# arch-chroot /mnt pacman -Sy --noconfirm --needed cmake clang
# installAurPackage netcoredbg

installAurPackage nvm

arch-chroot /mnt pacman -Sy --noconfirm --needed libkeybinder3 python-setproctitle python-pipenv
installAurPackage emote # Emoji picker, launch with Ctrl + Alt + E

# EXACT NAME MATCH: pacman -Q i3lock ALSO MATCHES i3lock-color, WHICH PROVIDES i3lock
if arch-chroot /mnt pacman -Qq | grep -qx i3lock; then
	arch-chroot /mnt pacman -R --noconfirm i3lock
fi

arch-chroot /mnt pacman -Sy --noconfirm --needed xcb-util-xrm
installAurPackage i3lock-color
arch-chroot /mnt pacman -Sy --noconfirm --needed imagemagick i3-wm
installAurPackage i3exit
installAurPackage betterlockscreen

arch-chroot2 yay -Syu --devel --noconfirm --answerclean None --answerdiff None --answeredit None

arch-chroot2 /bin/bash -l -- <<- EOF
	betterlockscreen -u ~/.dotfiles/images
EOF

# TODO: VERIFY THAT THIS WORKED, CANT IN THE CHROOT RIGHT NOW...
arch-chroot /mnt systemctl enable betterlockscreen@$USERNAME
# lock on sleep/suspend


arch-chroot2 /bin/bash -l -- <<- EOF
	source /usr/share/nvm/init-nvm.sh
	nvm install --lts
	nvm use --lts
	mkdir -p /home/$USERNAME/Pictures/screenshots
EOF

# arch-chroot /mnt ln -s /home/$USERNAME/.dotfiles/scripts/dmenu_recency /usr/local/bin/dmenu_recency
ln -sf /home/$USERNAME/.dotfiles/scripts/dmenu_recency /mnt/usr/local/bin/dmenu_recency
# PERMANENT ROOT ROLLBACK TO A SNAPPER SNAPSHOT, RESTORING MATCHING KERNELS FROM /.bootbackup
ln -sf /home/$USERNAME/.dotfiles/install/snapper-restore-root.sh /mnt/usr/local/bin/snapper-restore-root
# REFRESH THE ARCH ISO ON THE EFI PARTITION FOR THE GRUB "Arch Linux ISO" ENTRY
ln -sf /home/$USERNAME/.dotfiles/install/update-archiso.sh /mnt/usr/local/bin/update-archiso
# REVIEW/FIX THE FIRMWARE BOOT ENTRIES FOR GRUB
ln -sf /home/$USERNAME/.dotfiles/install/efi-boot-entries.sh /mnt/usr/local/bin/efi-boot-entries


if [ "$CONFIGURE_CLEVIS" == "y" ]; then
	echo -e "${GREEN}----------------------------------------${RESET}"
	echo -e "${GREEN}Configuring Clevis/Tang unlock on $CLEVIS_IFACE${RESET}"
	echo -e "${GREEN}----------------------------------------${RESET}"
	# SEE: ~/notes/neorg/work/computers/linux.norg -> "Unlocking using Tang/Clevis" -> Arch

	arch-chroot /mnt pacman -Sy --noconfirm --needed clevis mkinitcpio-netconf
	installAurPackage mkinitcpio-clevis-hook
	# THE INITRAMFS NEEDS THIS HOOK, SO DON'T CARRY ON WITHOUT IT
	arch-chroot /mnt pacman -Q mkinitcpio-clevis-hook > /dev/null || { echo -e "\033[31mmkinitcpio-clevis-hook is required for clevis, stopping${RESET}"; exit 1; }

	CLEVIS_HOOKS="netconf dns clevis"
	if [ "$CLEVIS_IFACE" == "wlan0" ]; then
		arch-chroot /mnt pacman -Sy --noconfirm --needed wpa_supplicant
		installAurPackage mkinitcpio-wifi
		arch-chroot /mnt pacman -Q mkinitcpio-wifi > /dev/null || { echo -e "\033[31mmkinitcpio-wifi is required for clevis over WiFi, stopping${RESET}"; exit 1; }
		mkdir -p /mnt/etc/wpa_supplicant
		arch-chroot /mnt wpa_passphrase "$CLEVIS_WIFI_SSID" "$CLEVIS_WIFI_PASSWORD" > /mnt/etc/wpa_supplicant/initcpio.conf
		chmod 400 /mnt/etc/wpa_supplicant/initcpio.conf
		CLEVIS_HOOKS="wifi $CLEVIS_HOOKS"
		# THE WIFI HOOK ADDS EVERY LOADED CFG80211 MODULE FROM lsmod. THE ISO LOADS wl, WHICH THE NEW SYSTEM LACKS
		if lsmod | grep -q '^wl ' && ! arch-chroot /mnt pacman -Q broadcom-wl > /dev/null 2>&1 && ! arch-chroot /mnt pacman -Q broadcom-wl-dkms > /dev/null 2>&1; then
			echo -e "${GREEN}Unloading the live ISO's wl module, the new system has no broadcom-wl and mkinitcpio would fail on it${RESET}"
			rmmod wl || echo -e "\033[31mCould not unload wl, mkinitcpio may fail with: module not found: 'wl'${RESET}"
		fi
	fi

	echo -e "${GREEN}Installing dns initcpio hook for $CLEVIS_IFACE${RESET}"
	mkdir -p /mnt/etc/initcpio/hooks /mnt/etc/initcpio/install
	cp /mnt/home/$USERNAME/.dotfiles/clevis/etc/initcpio/hooks/dns-$CLEVIS_IFACE /mnt/etc/initcpio/hooks/dns
	cp /mnt/home/$USERNAME/.dotfiles/clevis/etc/initcpio/install/dns /mnt/etc/initcpio/install/dns

	echo -e "${GREEN}Adding '$CLEVIS_HOOKS' before encrypt in mkinitcpio HOOKS${RESET}"
	if ! grep -q '^HOOKS=.* clevis ' /mnt/etc/mkinitcpio.conf; then
		sed -i.bak-clevis "/^HOOKS=/s/ encrypt / $CLEVIS_HOOKS encrypt /" /mnt/etc/mkinitcpio.conf
	fi

	echo -e "${GREEN}Adding network kernel params to GRUB${RESET}"
	if ! grep -q '^GRUB_CMDLINE_LINUX=.*ip=:::::' /mnt/etc/default/grub; then
		sed -i.bak-clevis "s|^GRUB_CMDLINE_LINUX=\"\(.*\)\"|GRUB_CMDLINE_LINUX=\"\1 ip=:::::$CLEVIS_IFACE:dhcp netconf_timeout=10\"|" /mnt/etc/default/grub
	fi

	# BUILD: {"t":N,"pins":{"tang":[{"url":"..."},...]}}
	TANG_PINS=$(echo "$TANG_URLS" | tr ',' '\n' | sed 's|.*|{"url":"&"}|' | paste -sd,)
	CLEVIS_CONFIG="{\"t\":$TANG_THRESHOLD,\"pins\":{\"tang\":[$TANG_PINS]}}"
	if [ -n "$(arch-chroot /mnt clevis luks list -d "$DEV_ROOT" 2> /dev/null)" ]; then
		echo -e "${GREEN}$DEV_ROOT already has a clevis binding, skipping bind${RESET}"
	else
		echo -e "${GREEN}Binding $DEV_ROOT with: $CLEVIS_CONFIG${RESET}"
		echo -e "${GREEN}Verify each Tang key thumbprint before trusting it${RESET}"
		echo -n "$LUKS_PASSWORD" | arch-chroot /mnt clevis luks bind -k - -d "$DEV_ROOT" sss "$CLEVIS_CONFIG"
	fi
	arch-chroot /mnt clevis luks list -d "$DEV_ROOT"

	arch-chroot /mnt mkinitcpio -P
	arch-chroot /mnt grub-mkconfig -o /boot/grub/grub.cfg
fi



if [ ${#FAILED_AUR[@]} -gt 0 ]; then
	echo -e "\033[31mThese AUR packages failed and need installing by hand (e.g. yay -S <pkg>): ${FAILED_AUR[*]}${RESET}"
fi

echo -e "${GREEN}Done${RESET}"
