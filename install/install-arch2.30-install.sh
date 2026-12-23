#!/bin/bash
set -e

# TODO:
# - [ ] GRUB remember last picked entry
# - [ ] GRUB Timeout
# - [ ] GRUB order LTS after current

source install-arch2.variables.sh

# DEFAULT TO YES ON A NON-VM WITH A SYSTEM BATTERY. SCOPE "Device" IS A PERIPHERAL (WIRELESS MOUSE/KEYBOARD), AND
# THE NAME ISN'T RELIABLE (BAT0, BAT1, axp288_fuel_gauge...). THE SYSFS READS CAN'T FAIL THE SCRIPT (set -e)
LAPTOP_DEFAULT=n
if ! systemd-detect-virt -q --vm; then
	for ps in /sys/class/power_supply/*; do
		[ "$(cat "$ps/type" 2> /dev/null)" == "Battery" ] || continue
		[ "$(cat "$ps/scope" 2> /dev/null)" != "Device" ] || continue
		LAPTOP_DEFAULT=y
		break
	done
fi

echo "DEV_BOOT="$(GET_VAR DEV_BOOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_BOOT (EFI partition): " | cut -d" " -f1)')
echo ""
echo "DEV_ROOT="$(GET_VAR DEV_ROOT '/dev/$(lsblk --list | fzf --header-lines=1 --prompt="Please select DEV_ROOT: " | cut -d" " -f1)')
echo ""
echo "LUKS_PASSWORD=$(GET_VAR LUKS_PASSWORD)"
echo "ENCRYPTED_BOOT=$(GET_YN ENCRYPTED_BOOT n "Encrypt /boot? GRUB will ask for the LUKS password. Choose N for clevis/Tang network unlock.")"
echo "NEW_HOSTNAME=$(GET_VAR NEW_HOSTNAME)"
echo "ROOT_PASSWORD=$(GET_VAR ROOT_PASSWORD)"
echo "USERNAME=$(GET_VAR USERNAME)"
echo "USER_PASSWORD=$(GET_VAR USER_PASSWORD)"
echo "CONFIGURE_QEMU=$(GET_YN CONFIGURE_QEMU n "Install virt-manager, libvirt, QEMU and swtpm for running virtual machines?")"
echo "CONFIGURE_LAPTOP=$(GET_YN CONFIGURE_LAPTOP $LAPTOP_DEFAULT "Laptop? Install TLP power saving and suspend-then-hibernate (on low battery) on lid close.")"
echo "CONFIGURE_XORG_TAPTOCLICK=$(GET_YN CONFIGURE_XORG_TAPTOCLICK $LAPTOP_DEFAULT "Enable touchpad tap-to-click and natural two-finger scrolling in Xorg? Mainly for laptops.")"
echo "CONFIGURE_ARCHISO_BOOT=$(GET_YN CONFIGURE_ARCHISO_BOOT y "Add an Arch Linux ISO entry to GRUB, so you can boot the installer/rescue system without a USB key? (Downloads and verifies the latest ISO from an NZ mirror onto the EFI partition)")"
# DEFAULT TO YES WHEN THE INSTALLER ITSELF IS RUNNING IN A VM
VM_GUEST_DEFAULT=n
if systemd-detect-virt -q --vm; then VM_GUEST_DEFAULT=y; fi
echo "CONFIGURE_VM_GUEST=$(GET_YN CONFIGURE_VM_GUEST $VM_GUEST_DEFAULT "Install QEMU/KVM guest tools (guest agent, shared clipboard, auto-resize with the virt-manager window)?")"
source ./variables

# START THE ISO DOWNLOAD NOW, IT RUNS WHILE PACSTRAP DOES. IT'S STAGED IN /mnt/var/cache, SO /mnt MUST BE THE REAL
# DISK AND NOT THE LIVE ISO'S SMALL RAM OVERLAY. setsid PUTS IT IN ITS OWN PROCESS GROUP (PID == PGID), SO THE EXIT
# TRAP CAN KILL IT TOGETHER WITH ITS curl IF THIS SCRIPT STOPS EARLY (ERROR OR Ctrl-C).
ARCHISO_PID=""
ARCHISO_LOG=/tmp/install-arch2.update-archiso.log
stop_archiso_download() {
	if [ -n "$ARCHISO_PID" ]; then kill -- "-$ARCHISO_PID" 2> /dev/null || true; fi
}
trap stop_archiso_download EXIT
if [ "$CONFIGURE_ARCHISO_BOOT" == "y" ]; then
	if mountpoint -q /mnt; then
		setsid ./update-archiso.sh --root /mnt --download-only > "$ARCHISO_LOG" 2>&1 &
		ARCHISO_PID=$!
		echo -e "${GREEN}Downloading the Arch Linux ISO in the background (log: $ARCHISO_LOG)${RESET}"
	else
		echo -e "\033[31m/mnt isn't a mountpoint, the Arch Linux ISO will be downloaded later instead${RESET}"
	fi
fi

DEVICE_UUID=$(blkid -s UUID -o value "$DEV_ROOT")
if [ -z "$DEVICE_UUID" ]; then
	echo -e "\033[31mCould not read the LUKS UUID of $DEV_ROOT${RESET}"
	exit 1
fi
echo "DEVICE_UUID=$DEVICE_UUID (from $DEV_ROOT)"

# THE RUNNER (install-arch2.run.sh) HAS ALREADY ASKED, SO DON'T PROMPT TWICE
if [ -z "$INSTALL_ARCH2_RUNNER" ]; then
	echo -e "${GREEN}Press any key to start installation...${RESET}"
	read -n 1
fi

# SET MIRRORS (ONLY ONCE, SO RE-RUNS DON'T KEEP APPENDING)
if ! grep -q '^Server = https://mirror.fsmg.org.nz' /etc/pacman.d/mirrorlist; then
sed -i 's/^Server/#Server/' /etc/pacman.d/mirrorlist
cat >> /etc/pacman.d/mirrorlist << 'EOF'
Server = https://mirror.fsmg.org.nz/archlinux/$repo/os/$arch
Server = https://mirror.2degrees.nz/archlinux/$repo/os/$arch
Server = https://archlinux.ourhome.kiwi/$repo/os/$arch
Server = http://mirror.fsmg.org.nz/archlinux/$repo/os/$arch
Server = http://mirror.2degrees.nz/archlinux/$repo/os/$arch
EOF
fi

# CPU MICROCODE FOR THIS MACHINE'S CPU. grub-mkconfig (BELOW) FINDS /boot/*-ucode.img AND LOADS IT AS THE FIRST
# INITRD, SO NO mkinitcpio microcode HOOK IS NEEDED. VMs CAN'T LOAD MICROCODE (THE HOST DOES IT), SO SKIP THERE.
UCODE_PKG=""
if ! systemd-detect-virt -q --vm; then
	if grep -q GenuineIntel /proc/cpuinfo; then UCODE_PKG=intel-ucode
	elif grep -q AuthenticAMD /proc/cpuinfo; then UCODE_PKG=amd-ucode
	fi
fi
echo -e "${GREEN}CPU microcode package: ${UCODE_PKG:-none}${RESET}"

pacstrap -K /mnt base linux linux-lts linux-firmware $UCODE_PKG \
	alacritty \
	base-devel \
	bat \
	bc \
	bluez bluez-utils blueman \
	btop \
	btrfs-progs \
	cmake \
	curl \
	dhcpcd \
	dmenu \
	docker docker-compose \
	dosbox \
	dunst \
	efibootmgr \
	fbset \
	fd \
	feh \
	flameshot xdotool \
	fzf \
	git \
	gnome-keyring seahorse \
	grub-btrfs \
	i3 \
	imake \
	inotify-tools \
	iotop \
	jq \
	less \
	lightdm \
	lightdm-slick-greeter \
	lsof \
	man \
	mono \
	mono-msbuild \
	ncdu \
	neovim \
	network-manager-applet \
	networkmanager \
	networkmanager-l2tp strongswan \
	nginx \
	noto-fonts \
	noto-fonts-emoji \
	noto-fonts-extra \
	nuget \
	numlockx \
	openssh \
	pacman-contrib \
	pam-u2f \
	pcmanfm \
	picom \
	polkit \
	polkit-gnome `# polkit agent. Not lxsession (lxpolkit): its dialog can't take a second (TOTP) prompt` \
	ranger ueberzug \
	redshift \
	remmina freerdp libvncserver \
	ripgrep \
	rsync \
	sbctl \
	signal-desktop discord \
	silicon \
	snap-pac \
	snapper \
	spotify-launcher \
	sshfs \
	stow \
	sudo \
	systemd \
	tesseract-data-eng \
	tmux \
	tokei \
	tree \
	tree-sitter-cli \
	ttf-cascadia-code-nerd \
	udisks2 udisks2-btrfs udiskie \
	ufw \
	unzip \
	wget \
	wireplumber pipewire-pulse pavucontrol playerctl \
	xclip \
	xdg-user-dirs \
	xorg \
	xorg-xinit \
	xorg-xkill \
	xorg-xrandr \
	zathura zathura-pdf-poppler \
	zip \
	zoxide \
	zram-generator \
	zsh


echo -e "${GREEN}Generate fstab${RESET}"
if ! grep -q '^UUID=' /mnt/etc/fstab; then
	genfstab -U /mnt >> /mnt/etc/fstab
fi
# DROP subvolid= SO MOUNTS GO BY SUBVOLUME NAME ONLY. AFTER A SNAPPER ROLLBACK, @ IS A NEW SUBVOLUME WITH A
# DIFFERENT ID AND A STALE subvolid WOULD STOP / FROM MOUNTING.
sed -i 's/,subvolid=[0-9]*//' /mnt/etc/fstab

echo -e "${GREEN}Executing in chroot from here${RESET}"

arch-chroot /mnt ln -sf /usr/share/zoneinfo/Pacific/Auckland /etc/localtime
arch-chroot /mnt hwclock --systohc
arch-chroot /mnt sed -i 's/#en_NZ.UTF-8 UTF-8/en_NZ.UTF-8 UTF-8/g' /etc/locale.gen
arch-chroot /mnt locale-gen
echo "LANG=en_NZ.UTF-8" > /mnt/etc/locale.conf

echo "$NEW_HOSTNAME" > /mnt/etc/hostname
if ! grep -q "localhost   $NEW_HOSTNAME" /mnt/etc/hosts; then
	echo "127.0.0.1	 localhost.localdomain   localhost   $NEW_HOSTNAME" >> /mnt/etc/hosts
	echo "::1	 localhost.localdomain   localhost   $NEW_HOSTNAME" >> /mnt/etc/hosts
fi

sed -i 's/^#Color/Color/g' /mnt/etc/pacman.conf
sed -i 's/^#ParallelDownloads = 5/ParallelDownloads = 10/g' /mnt/etc/pacman.conf
# sed -i.bak '/^HOOKS=/s/block/block encrypt/' /mnt/etc/mkinitcpio.conf
echo -e "${GREEN}Configure mkinitcpio.conf${RESET}"
cat << EOF > /mnt/etc/mkinitcpio.conf
MODULES=(btrfs)
BINARIES=(/usr/bin/btrfs /usr/bin/curl)
FILES=()
# resume COMES AFTER encrypt (THE SWAPFILE IS INSIDE LUKS) AND BEFORE filesystems (MOUNTING ROOT BEFORE
# RESUMING CAN CORRUPT IT). NO resume=/resume_offset= NEEDED ON UEFI: systemd STORES THE SWAPFILE LOCATION
# IN THE HibernateLocation EFI VARIABLE WHEN HIBERNATING AND THE resume HOOK READS IT BACK.
# grub-btrfs-overlayfs (LAST) LETS READ-ONLY SNAPPER SNAPSHOTS BOOT FROM THE GRUB MENU, WRITES GO TO RAM.
HOOKS=(base udev autodetect keyboard keymap modconf block encrypt resume filesystems fsck grub-btrfs-overlayfs)
EOF


# ONLY EMBED A KEYFILE IN THE INITRAMFS WHEN /boot IS ENCRYPTED. GRUB THEN PROMPTS ONCE AND THE KEYFILE
# AVOIDS A SECOND PROMPT. WITH AN UNENCRYPTED /boot THE KEYFILE WOULD SIT IN PLAINTEXT ON THE ESP AND
# AUTO-UNLOCK ROOT, DEFEATING THE ENCRYPTION.
CRYPTKEY_PARAM=""
if [ "$ENCRYPTED_BOOT" == "y" ]; then
	if [ ! -f /mnt/etc/cryptsetup-keys.d/root.key ]; then
		echo -e "${GREEN}Generate key for unlocking root${RESET}"
		dd bs=512 count=4 if=/dev/random iflag=fullblock | arch-chroot /mnt install -m 0600 /dev/stdin /etc/cryptsetup-keys.d/root.key
		echo -n "$LUKS_PASSWORD" | cryptsetup luksAddKey --key-file - $DEV_ROOT /mnt/etc/cryptsetup-keys.d/root.key
	fi
	sed -i.bak '/^FILES=/s|(.*)|(/etc/cryptsetup-keys.d/root.key)|' /mnt/etc/mkinitcpio.conf
	CRYPTKEY_PARAM=" cryptkey=rootfs:/etc/cryptsetup-keys.d/root.key"
fi

echo -e "${GREEN}Set password for root${RESET}"
printf '%s' "$ROOT_PASSWORD" | arch-chroot /mnt passwd --stdin

echo -e "${GREEN}Create user $USERNAME${RESET}"
if ! arch-chroot /mnt id -u "$USERNAME" &> /dev/null; then
	arch-chroot /mnt useradd -m -G wheel,storage,power -g users -s /bin/zsh "$USERNAME"
fi
printf '%s' "$USER_PASSWORD" | arch-chroot /mnt passwd "$USERNAME" --stdin
sed -i.bak 's/# %wheel ALL=(ALL:ALL) ALL/%wheel ALL=(ALL:ALL) ALL/g' /mnt/etc/sudoers

echo -e "${GREEN}Configure snapper${RESET}"
# root: SNAPSHOTS LIVE IN THE TOP-LEVEL @snapshots SUBVOLUME (MOUNTED AT /.snapshots) SO THEY SURVIVE A ROLLBACK
# OF @. create-config INSISTS ON CREATING ITS OWN NESTED /.snapshots, SO SWAP IT FOR THE @snapshots MOUNT.
if [ ! -f /mnt/etc/snapper/configs/root ]; then
	umount /mnt/.snapshots
	rmdir /mnt/.snapshots
	arch-chroot /mnt snapper --no-dbus -c root create-config /
	arch-chroot /mnt btrfs subvolume delete /.snapshots
	mkdir /mnt/.snapshots
	mount -o defaults,noatime,ssd,compress=zstd,subvol=@snapshots /dev/mapper/root /mnt/.snapshots
fi
chmod 750 /mnt/.snapshots
# PACMAN PRE/POST PAIRS (snap-pac, root ONLY BY DEFAULT) ARE THE NUMBER SNAPSHOTS
arch-chroot /mnt snapper --no-dbus -c root set-config \
	TIMELINE_CREATE=yes TIMELINE_CLEANUP=yes \
	TIMELINE_LIMIT_HOURLY=8 TIMELINE_LIMIT_DAILY=7 TIMELINE_LIMIT_WEEKLY=3 \
	TIMELINE_LIMIT_MONTHLY=3 TIMELINE_LIMIT_YEARLY=0 \
	NUMBER_CLEANUP=yes NUMBER_LIMIT=20 NUMBER_LIMIT_IMPORTANT=10

# home: SNAPSHOTS NESTED IN @home AT /home/.snapshots, BROWSABLE BY THE USER WITHOUT sudo
if [ ! -f /mnt/etc/snapper/configs/home ]; then
	arch-chroot /mnt snapper --no-dbus -c home create-config /home
fi
arch-chroot /mnt snapper --no-dbus -c home set-config \
	TIMELINE_CREATE=yes TIMELINE_CLEANUP=yes \
	TIMELINE_LIMIT_HOURLY=8 TIMELINE_LIMIT_DAILY=7 TIMELINE_LIMIT_WEEKLY=3 \
	TIMELINE_LIMIT_MONTHLY=6 TIMELINE_LIMIT_YEARLY=0 \
	ALLOW_USERS="$USERNAME" SYNC_ACL=yes

# ~/.cache AS A NESTED SUBVOLUME KEEPS CONSTANTLY-CHANGING CACHES OUT OF home SNAPSHOTS
if ! arch-chroot /mnt btrfs subvolume show /home/$USERNAME/.cache &> /dev/null; then
	rm -rf /mnt/home/$USERNAME/.cache
	arch-chroot /mnt btrfs subvolume create /home/$USERNAME/.cache
	arch-chroot /mnt chown $USERNAME:users /home/$USERNAME/.cache
	chmod 700 /mnt/home/$USERNAME/.cache
fi

# VM DISK IMAGES REWRITE IN PLACE CONSTANTLY, NO-COW AVOIDS HEAVY FRAGMENTATION ON BTRFS (NEW FILES INHERIT IT)
mkdir -p /mnt/var/lib/libvirt/images
chattr +C /mnt/var/lib/libvirt/images

echo -e "${GREEN}Configure GRUB${RESET}"
if [ "$ENCRYPTED_BOOT" == "y" ]; then
	# GRUB ONLY NEEDS TO UNLOCK LUKS WHEN /boot LIVES INSIDE IT
	sed -i 's/^#GRUB_ENABLE_CRYPTODISK=/GRUB_ENABLE_CRYPTODISK=/' /mnt/etc/default/grub
fi
sed -i '/^GRUB_PRELOAD_MODULES=/{/btrfs/!s/part_gpt/btrfs part_gpt/}' /mnt/etc/default/grub
sed -i.bak "/^GRUB_CMDLINE_LINUX=/s|\".*\"|\"cryptdevice=UUID=$DEVICE_UUID:root root=/dev/mapper/root${CRYPTKEY_PARAM}\"|" /mnt/etc/default/grub

if [ "$ENCRYPTED_BOOT" == "y" ]; then ESP_DIR=/efi; else ESP_DIR=/boot; fi
arch-chroot /mnt grub-install --target=x86_64-efi --efi-directory=$ESP_DIR --bootloader-id=GRUB
if [ "$ESP_CREATED" == "y" ]; then
	# THIS ESP WAS CREATED BY 10-partition, SO IT'S OURS ALONE: ALSO INSTALL TO THE FALLBACK PATH
	# \EFI\BOOT\BOOTX64.EFI, WHICH FIRMWARE BOOTS FROM ANY DISK EVEN WITHOUT A (VALID) NVRAM ENTRY.
	arch-chroot /mnt grub-install --target=x86_64-efi --efi-directory=$ESP_DIR --removable
fi
# grub-install WON'T CREATE ITS EFI ENTRY IF ONE CALLED GRUB ALREADY POINTS AT \EFI\GRUB\grubx64.efi, EVEN
# WHEN THAT ENTRY IS FOR A PARTITION FROM A PREVIOUS INSTALL THAT A WIPE DELETED. REVIEW THE ENTRIES
# INTERACTIVELY: CREATE/REMOVE/REORDER, NOTHING CHANGES WITHOUT ASKING.
echo -e "${GREEN}Review EFI boot entries${RESET}"
./efi-boot-entries.sh --esp-dev "$DEV_BOOT"

if [ "$CONFIGURE_ARCHISO_BOOT" == "y" ]; then
	# DOWNLOADS + VERIFIES THE LATEST VERSIONED ISO ONTO THE ESP AND INSTALLS /etc/grub.d/45_archiso.
	# THE SAME SCRIPT UPDATES THE ISO LATER ON THE INSTALLED SYSTEM (update-archiso).
	if [ -n "$ARCHISO_PID" ]; then
		echo -e "${GREEN}Waiting for the background ISO download (log: $ARCHISO_LOG)${RESET}"
		wait "$ARCHISO_PID" || echo -e "\033[31mBackground ISO download failed, see $ARCHISO_LOG${RESET}"
		ARCHISO_PID=""
	fi
	echo -e "${GREEN}Adding the Arch Linux ISO to the EFI partition${RESET}"
	./update-archiso.sh --root /mnt || echo -e "\033[31mArch ISO setup failed, continuing without the GRUB ISO entry${RESET}"
fi

arch-chroot /mnt grub-mkconfig -o /boot/grub/grub.cfg
arch-chroot /mnt mkinitcpio -P

# TODO: This could probably come from stow....?
sed -i.bak 's|^#greeter-session=.*$|greeter-session=lightdm-slick-greeter|' /mnt/etc/lightdm/lightdm.conf

echo -e "${GREEN}Enable services${RESET}"
arch-chroot /mnt /bin/bash -- << EOF
	systemctl enable lightdm.service
	systemctl enable sshd
	systemctl enable bluetooth
	systemctl enable NetworkManager.service
	systemctl enable paccache.timer
	systemctl enable snapper-timeline.timer
	systemctl enable snapper-cleanup.timer
	systemctl enable snapper-boot.timer
	systemctl enable grub-btrfsd.service
	systemctl enable systemd-resolved.service
	systemctl enable docker
	systemctl enable fstrim.timer
EOF

# zram-generator ONLY CREATES zram0 WHEN THIS CONFIG EXISTS. ITS HIGHER PRIORITY MAKES IT THE EVERYDAY SWAP,
# WHILE HIBERNATION STILL GOES TO THE DISK SWAPFILE (systemd NEVER HIBERNATES TO ZRAM).
echo -e "${GREEN}Configure zram swap${RESET}"
cat << EOF > /mnt/etc/systemd/zram-generator.conf
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
swap-priority = 100
EOF

echo -e "${GREEN}Configuring makepkg${RESET}"
# DISABLE COMPRESSION
# arch-chroot /mnt sed -i 's/^PKGEXT.*/PKGEXT=".pkg.tar"/' /etc/makepkg.conf
# DISABLE DEBUGGING
arch-chroot /mnt sed -i 's/\(OPTIONS=.*\)debug/\1!debug/' /etc/makepkg.conf

# echo -e "${GREEN}Hardening /tmp and /dev/shm by setting noexec${RESET}"
# tmp=$(arch-chroot /mnt findmnt /tmp --output SOURCE,FSTYPE,OPTIONS | tail -n1)
# devshm=$(arch-chroot /mnt findmnt /dev/shm --output SOURCE,FSTYPE,OPTIONS | tail -n1)
# arch-chroot /mnt bash -c "cat >> /etc/fstab" << EOF
# $(echo $tmp | sed "s/^tmpfs/tmpfs    \/tmp/"),noexec 0 0
# $(echo $devshm | sed "s/^tmpfs/tmpfs    \/dev\/shm/"),noexec 0 0
# EOF

# FROM: https://wiki.archlinux.org/title/Sysctl#Configuration
echo -e "${GREEN}Enable SysRq${RESET}"
echo "kernel.sysrq=1" > /mnt/etc/sysctl.d/99-sysctl.conf

#echo "Configuring ufw rules"
#arch-chroot /mnt ufw allow from 192.168.111.0/24 to any app SSH
#arch-chroot /mnt ufw allow from 192.168.114.0/24 to any app SSH
#echo "Enable ufw? (y/n)"
#read enable_ufw
#if [ "$enable_ufw" == "y" ]; then
	#arch-chroot /mnt ufw enable
#fi


if [ "$CONFIGURE_XORG_TAPTOCLICK" == "y" ]; then
	echo -e "${GREEN}Configure Xorg${RESET}"
	# FROM: https://cravencode.com/post/essentials/enable-tap-to-click-in-i3wm/
	mkdir -p /mnt/etc/X11/xorg.conf.d
	cat << EOF > /mnt/etc/X11/xorg.conf.d/90-touchpad.conf
Section "InputClass"
	Identifier "touchpad"
	MatchIsTouchpad "on"
	Driver "libinput"
	Option "Tapping" "on"
	Option "TappingButtonMap" "lrm"
	Option "NaturalScrolling" "on"
	Option "ScrollMethod" "twofinger"
EndSection
EOF
fi

if [ "$CONFIGURE_LAPTOP" == "y" ]; then
	echo -e "${GREEN}Configure laptop (TLP, suspend-then-hibernate)${RESET}"
	./install-tlp.sh --root /mnt
	# NO LOGIND RELOAD, THE INSTALLED SYSTEM ISN'T RUNNING
	install -Dm644 ../systemd/etc/systemd/logind.conf.d/10-lid.conf /mnt/etc/systemd/logind.conf.d/10-lid.conf
	install -Dm644 ../systemd/etc/systemd/sleep.conf.d/10-hibernate-delay.conf /mnt/etc/systemd/sleep.conf.d/10-hibernate-delay.conf
fi

if [ "$CONFIGURE_QEMU" == "y" ]; then
	echo -e "${GREEN}Configure QEMU${RESET}"
	arch-chroot /mnt pacman --noconfirm --needed -Syu virt-manager libvirt qemu virt-viewer swtpm
fi

if [ "$CONFIGURE_VM_GUEST" == "y" ]; then
	echo -e "${GREEN}Configure QEMU/KVM guest tools${RESET}"
	# BOTH START FROM UDEV WHEN THEIR virtio CHANNELS APPEAR, SO THERE'S NOTHING TO ENABLE. THE SESSION AGENT
	# (spice-vdagent) IS STARTED BY i3, AND STEP 50 STOWS THE AUTO-RESIZE UDEV RULE (qemu-guest)
	arch-chroot /mnt pacman --noconfirm --needed -Syu qemu-guest-agent spice-vdagent
fi

echo -e "${GREEN}Done${RESET}"
