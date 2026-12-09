#!/bin/bash
# Download the latest Arch Linux ISO onto the EFI partition, for the GRUB "Arch Linux ISO" boot entry.
#
# Usage: sudo update-archiso [--root DIR] [--force] [--download-only]
#   --root DIR       work on a system mounted at DIR instead of / (the installer uses --root /mnt).
#                    grub-mkconfig is skipped, the installer runs it later.
#   --force          download again even if the latest ISO is already there
#   --download-only  only download and verify the ISO into DIR/var/cache/update-archiso/, leaving the ESP and
#                    GRUB alone. The installer runs this in the background, a later normal run installs it.
#
# The ISO is verified against the mirror's sha256sums.txt and its PGP signature (pacman-key -v, i.e. the
# Arch release keys in archlinux-keyring), then replaces any older ISO in <ESP>/archiso/. The GRUB script
# /etc/grub.d/45_archiso finds whatever ISOs are there each time grub-mkconfig runs.
# The download is staged in DIR/var/cache/update-archiso/ and a partial one is resumed by the next run.

set -euo pipefail

MIRROR=${ARCHISO_MIRROR:-https://mirror.fsmg.org.nz/archlinux/iso/latest}
GREEN="\033[32m"
RED="\033[31m"
RESET="\033[0m"

ROOT=/
FORCE=n
DOWNLOAD_ONLY=n
while [ $# -gt 0 ]; do
	case "$1" in
		--root) ROOT="$2"; shift ;;
		--force) FORCE=y ;;
		--download-only) DOWNLOAD_ONLY=y ;;
		-h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) echo "Unknown option: $1"; exit 1 ;;
	esac
	shift
done
ROOT=${ROOT%/}
[ "$(id -u)" -eq 0 ] || { echo "Run as root (sudo)"; exit 1; }

die() { echo -e "${RED}$*${RESET}"; exit 1; }

# THE ESP IS /efi WHEN /boot IS ENCRYPTED (INSIDE ROOT), OTHERWISE IT'S /boot ITSELF. NOT NEEDED TO ONLY DOWNLOAD.
if [ "$DOWNLOAD_ONLY" == "n" ]; then
	if mountpoint -q "$ROOT/efi"; then
		ESP=$ROOT/efi
	elif mountpoint -q "$ROOT/boot"; then
		ESP=$ROOT/boot
	else
		die "Can't find the EFI partition at $ROOT/efi or $ROOT/boot"
	fi
	[ "$(findmnt -no FSTYPE "$ESP")" == "vfat" ] || die "$ESP isn't a FAT (EFI) partition"
	ISO_DIR=$ESP/archiso
fi

# curl CLOSES THE LOCK FD (9, TAKEN BELOW) SO A STRAY curl CAN'T KEEP HOLDING THE LOCK AFTER THIS SCRIPT ENDS
curl() { command curl "$@" 9>&-; }

install_grub_script() {
	cat << 'GRUBD' > "$ROOT/etc/grub.d/45_archiso"
#!/bin/sh
# Installed by update-archiso: a GRUB entry for each Arch ISO in <ESP>/archiso/ (newest first).
# Boots via the ISO's own boot/grub/loopback.cfg, which passes img_dev/img_loop to archiso.
set -e
esp=""
for dir in /efi /boot; do
	if [ -d "$dir/archiso" ]; then esp=$dir; break; fi
done
[ -n "$esp" ] || exit 0
uuid=$(grub-probe --target=fs_uuid "$esp/archiso")
for iso in $(ls -1r "$esp"/archiso/archlinux-*-x86_64.iso 2> /dev/null); do
	name=$(basename "$iso")
	version=${name#archlinux-}
	version=${version%-x86_64.iso}
	echo "Found Arch ISO: $iso" >&2
	cat << EOF
menuentry "Arch Linux ISO $version (installer / rescue)" --class arch {
	set iso_path="/archiso/$name"
	export iso_path
	search --no-floppy --fs-uuid --set=root $uuid
	loopback loop "\$iso_path"
	set root=(loop)
	configfile /boot/grub/loopback.cfg
}
EOF
done
GRUBD
	chmod 755 "$ROOT/etc/grub.d/45_archiso"
}

update_grub() {
	if [ "$ROOT" == "" ]; then
		grub-mkconfig -o /boot/grub/grub.cfg
	fi
}

echo "Checking $MIRROR for the latest ISO"
SUMS=$(curl -fsSL --connect-timeout 20 --max-time 60 --retry 5 --retry-all-errors "$MIRROR/sha256sums.txt") || die "Couldn't download $MIRROR/sha256sums.txt"
ISO_NAME=$(echo "$SUMS" | awk '$2 ~ /^archlinux-[0-9.]+-x86_64\.iso$/ {print $2}' | sort | tail -n1)
ISO_SHA=$(echo "$SUMS" | awk -v name="$ISO_NAME" '$2 == name {print $1}')
[ -n "$ISO_NAME" ] && [ -n "$ISO_SHA" ] || die "No versioned ISO listed in sha256sums.txt"

STAGE=$ROOT/var/cache/update-archiso
if [ "$DOWNLOAD_ONLY" == "n" ]; then
	mkdir -p "$ISO_DIR"
	if [ -f "$ISO_DIR/$ISO_NAME" ] && [ "$FORCE" == "n" ]; then
		echo -e "${GREEN}$ISO_NAME is already the latest, nothing to download${RESET}"
		rm -f "$STAGE"/archlinux-*-x86_64.iso "$STAGE"/archlinux-*-x86_64.iso.sig
		install_grub_script
		update_grub
		exit 0
	fi
fi

# STAGE ON THE ROOT FILESYSTEM, NOT THE SMALL ESP OR A RAM-BACKED /tmp, AND VERIFY BEFORE TOUCHING THE ESP.
# A FIXED DIRECTORY (STAGE, SET ABOVE), SO A RUN CAN RESUME OR REUSE WHAT AN EARLIER (OR BACKGROUND) RUN DOWNLOADED.
mkdir -p "$STAGE"
# ONE INSTANCE AT A TIME ON THE STAGING DIRECTORY. THE LOCK IS RELEASED WHEN THIS SCRIPT EXITS.
exec 9> "$STAGE/.lock"
if ! flock -n 9; then
	echo "Waiting for the background ISO download to finish..."
	flock 9
fi

# THE PROGRESS BAR ONLY MAKES SENSE ON A TERMINAL, NOT IN A LOG FILE
PROGRESS=(-sS)
if [ -t 2 ]; then PROGRESS=(--progress-bar); fi

# GIVE UP ON A STALLED TRANSFER (UNDER 1KB/s FOR 60s) AND RETRY, RESUMING WHERE IT LEFT OFF
CURL_OPTS=(-fL --connect-timeout 20 --speed-limit 1024 --speed-time 60 --retry 10 --retry-delay 5 --retry-all-errors)

verify_checksum() {
	echo "$ISO_SHA  $STAGE/$ISO_NAME" | sha256sum -c --status -
}

# WHEN RUN FROM THE ARCH LIVE SYSTEM AND IT IS THE SAME RELEASE, COPY THE ISO FROM THE BOOT MEDIUM INSTEAD OF
# DOWNLOADING IT AGAIN. THE MEDIUM CAN BE BIGGER THAN THE ISO (A USB KEY), SO COPY EXACTLY THE ISO'S SIZE.
copy_from_live_medium() {
	local bootmnt=/run/archiso/bootmnt dev size
	mountpoint -q "$bootmnt" || return 1
	[ "archlinux-$(cat "$bootmnt/arch/version" 2> /dev/null)-x86_64.iso" == "$ISO_NAME" ] || return 1
	dev=$(findmnt -no SOURCE "$bootmnt") || return 1
	size=$(curl -fsSIL "${CURL_OPTS[@]}" "$MIRROR/$ISO_NAME" | tr -d '\r' | awk 'tolower($1) == "content-length:" {n=$2} END {print n}')
	[ -n "$size" ] || return 1
	echo "The live system is $ISO_NAME, copying it from $dev instead of downloading"
	if head -c "$size" "$dev" 9>&- > "$STAGE/$ISO_NAME" && verify_checksum; then return 0; fi
	rm -f "$STAGE/$ISO_NAME"
	return 1
}

# REUSE A COMPLETE DOWNLOAD, ELSE COPY FROM THE LIVE MEDIUM, ELSE DOWNLOAD (RESUMING A PARTIAL FILE).
# A FILE THAT FAILS THE CHECKSUM AFTER A FULL DOWNLOAD IS DISCARDED. A PARTIAL ONE IS KEPT FOR THE NEXT RUN.
if [ -f "$STAGE/$ISO_NAME" ] && verify_checksum; then
	echo "$ISO_NAME is already downloaded"
elif ! copy_from_live_medium; then
	echo "Downloading $ISO_NAME"
	curl "${CURL_OPTS[@]}" -C - "${PROGRESS[@]}" -o "$STAGE/$ISO_NAME" "$MIRROR/$ISO_NAME" || die "Couldn't download $ISO_NAME"
	verify_checksum || { rm -f "$STAGE/$ISO_NAME"; die "Checksum mismatch, keeping the existing ISO"; }
fi
curl "${CURL_OPTS[@]}" -sS -o "$STAGE/$ISO_NAME.sig" "$MIRROR/$ISO_NAME.sig" || die "Couldn't download $ISO_NAME.sig"

echo "Verifying signature"
pacman-key -v "$STAGE/$ISO_NAME.sig" || die "Signature verification failed, keeping the existing ISO"

if [ "$DOWNLOAD_ONLY" == "y" ]; then
	echo -e "${GREEN}Downloaded and verified $STAGE/$ISO_NAME${RESET}"
	exit 0
fi

# ROOM CHECK: THE NEW ISO HAS TO FIT ONCE THE OLD ONES ARE REMOVED
NEW_KB=$(du -k "$STAGE/$ISO_NAME" | cut -f1)
FREE_KB=$(df -k --output=avail "$ESP" | tail -n1 | tr -dc '0-9')
OLD_KB=0
for old in "$ISO_DIR"/archlinux-*-x86_64.iso; do
	[ -f "$old" ] && OLD_KB=$((OLD_KB + $(du -k "$old" | cut -f1)))
done
[ $((FREE_KB + OLD_KB)) -gt $((NEW_KB + 10240)) ] || die "Not enough room on $ESP for $ISO_NAME"

rm -f "$ISO_DIR"/archlinux-*-x86_64.iso
cp "$STAGE/$ISO_NAME" "$ISO_DIR/$ISO_NAME.part"
mv "$ISO_DIR/$ISO_NAME.part" "$ISO_DIR/$ISO_NAME"
echo -e "${GREEN}Installed $ISO_DIR/$ISO_NAME${RESET}"
# DON'T LEAVE 1.4G ON THE ROOT FILESYSTEM (AND IN ITS SNAPSHOTS), INCLUDING OLDER RELEASES
rm -f "$STAGE"/archlinux-*-x86_64.iso "$STAGE"/archlinux-*-x86_64.iso.sig

install_grub_script
update_grub
